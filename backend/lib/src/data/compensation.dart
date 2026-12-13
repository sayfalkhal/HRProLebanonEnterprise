import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class CompensationData {
  CompensationData(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final permitted = await tx.execute(
      Sql.named(
        "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
      ),
      parameters: {'company': company, 'employee': employee},
    );
    if (permitted.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,revision,payload_ciphertext,created_at::text
        FROM hr.employee_compensation
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
        ORDER BY effective_from DESC,revision DESC LIMIT 100
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      result.add({
        'id': row[0],
        'effective_from': row[1],
        'revision': row[2],
        'salary': await cipher.decrypt(
          row[3] as List<int>,
          company: company,
          employee: employee,
        ),
        'created_at': row[4],
      });
    }
    return result;
  });

  Future<Map<String, dynamic>> add({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int version,
    required String effectiveFrom,
    required Map<String, dynamic> salary,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.compensation.create',
      employee,
      version,
      effectiveFrom,
      cipher.fingerprint(jsonEncode(salary)),
    ]),
    mutate: (tx) async {
      final permitted = await tx.execute(
        Sql.named(
          "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company, 'employee': employee},
      );
      if (permitted.single[0] != true) throw const OperationDenied();

      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT version FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid) AND archived_at IS NULL
            AND version=@version
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': version,
        },
      );
      if (employeeRows.isEmpty) throw const OperationConflict();

      final revisionRows = await tx.execute(
        Sql.named('''
          SELECT COALESCE(MAX(revision),0)+1
          FROM hr.employee_compensation
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND effective_from=CAST(@effective AS date)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'effective': effectiveFrom,
        },
      );
      final revision = revisionRows.single[0] as int;
      final encrypted = await cipher.encrypt(
        salary,
        company: company,
        employee: employee,
      );
      final compensationRows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_compensation(
            company_id,employee_id,effective_from,revision,payload_ciphertext,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@effective AS date),@revision,@payload,CAST(@actor AS uuid))
          RETURNING id::text
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'effective': effectiveFrom,
          'revision': revision,
          'payload': encrypted,
          'actor': actor,
        },
      );
      final updatedRows = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
          RETURNING version
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      final newVersion = updatedRows.single[0] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_history(
            company_id,employee_id,user_id,action,version,changed_fields)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
            'compensation_changed',@version,ARRAY['compensation'])
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'actor': actor,
          'version': newVersion,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            'employee.compensation_changed',CAST(@employee AS uuid),
            CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'employee': employee,
          'details': jsonEncode({
            'changed_fields': ['compensation'],
          }),
        },
      );
      return {
        'id': compensationRows.single[0],
        'effective_from': effectiveFrom,
        'revision': revision,
        'salary': salary,
        'employee_version': newVersion,
      };
    },
  );

  Future<Map<String, dynamic>> increaseBaseSalary({
    required String actor,
    required String company,
    required String operation,
    required String effectiveFrom,
    required int increaseBasisPoints,
    required List<({String employee, int version})> employees,
  }) async {
    if (increaseBasisPoints < 1 ||
        increaseBasisPoints > 100000 ||
        employees.isEmpty ||
        employees.length > 100 ||
        employees.map((row) => row.employee).toSet().length !=
            employees.length) {
      throw const OperationConflict();
    }
    final orderedEmployees = employees.toList()
      ..sort((a, b) => a.employee.compareTo(b.employee));
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      resolveScopeBranches: (tx) async {
        final branches = <String>{};
        for (final selected in orderedEmployees) {
          final scoped = await tx.execute(
            Sql.named('''
              SELECT branch_id::text
              FROM hr.lock_authorized_employee(
                CAST(@company AS uuid),CAST(@employee AS uuid),
                ARRAY['employee.manage','employee.read_sensitive']::text[])
            '''),
            parameters: {
              'company': company,
              'employee': selected.employee,
            },
          );
          if (scoped.isEmpty) throw const OperationDenied();
          final branch = scoped.single[0] as String?;
          if (branch != null) branches.add(branch.toLowerCase());
        }
        return branches.isEmpty ? null : branches.toList()..sort();
      },
      canonicalInput: jsonEncode([
        'employee.compensation.salary_increase',
        effectiveFrom,
        increaseBasisPoints,
        [for (final row in orderedEmployees) [row.employee, row.version]],
      ]),
      mutate: (tx) async {
        final updated = <Map<String, Object?>>[];
        for (final selected in orderedEmployees) {
          final scoped = await tx.execute(
            Sql.named('''
              SELECT branch_id::text
              FROM hr.lock_authorized_employee(
                CAST(@company AS uuid),CAST(@employee AS uuid),
                ARRAY['employee.manage','employee.read_sensitive']::text[])
            '''),
            parameters: {
              'company': company,
              'employee': selected.employee,
            },
          );
          if (scoped.isEmpty) throw const OperationDenied();

          final employeeRows = await tx.execute(
            Sql.named('''
              SELECT version,hire_date::text
              FROM hr.employee
              WHERE company_id=CAST(@company AS uuid)
                AND id=CAST(@employee AS uuid) AND status='active'
                AND archived_at IS NULL AND version=@version
                AND hire_date<=CAST(@effective AS date)
              FOR UPDATE
            '''),
            parameters: {
              'company': company,
              'employee': selected.employee,
              'version': selected.version,
              'effective': effectiveFrom,
            },
          );
          if (employeeRows.isEmpty) throw const OperationConflict();

          final futureCompensation = await tx.execute(
            Sql.named('''
              SELECT 1 FROM hr.employee_compensation
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND effective_from>=CAST(@effective AS date)
              LIMIT 1
            '''),
            parameters: {
              'company': company,
              'employee': selected.employee,
              'effective': effectiveFrom,
            },
          );
          if (futureCompensation.isNotEmpty) throw const OperationConflict();

          final previousCompensation = await tx.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_compensation
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND effective_from<CAST(@effective AS date)
              ORDER BY effective_from DESC,revision DESC LIMIT 1
            '''),
            parameters: {
              'company': company,
              'employee': selected.employee,
              'effective': effectiveFrom,
            },
          );

          Map<String, dynamic> salary;
          if (previousCompensation.isNotEmpty) {
            salary = await cipher.decrypt(
              previousCompensation.single[0] as List<int>,
              company: company,
              employee: selected.employee,
            );
          } else {
            final contracts = await tx.execute(
              Sql.named('''
                SELECT c.payload_ciphertext,
                  CASE
                    WHEN approval.id IS NULL THEN 'grandfathered'
                    WHEN approval.event_type='approved'
                      AND approval.contract_version=c.version-1 THEN 'approved'
                    ELSE 'draft'
                  END AS approval_status
                FROM hr.employee_contract c
                LEFT JOIN LATERAL (
                  SELECT id,event_type,contract_version
                  FROM hr.employee_contract_approval_event e
                  WHERE e.company_id=c.company_id AND e.employee_id=c.employee_id
                    AND e.contract_id=c.id
                  ORDER BY e.id DESC LIMIT 1
                ) approval ON TRUE
                WHERE c.company_id=CAST(@company AS uuid)
                  AND c.employee_id=CAST(@employee AS uuid)
                  AND c.status='signed'
                  AND c.starts_on<=CAST(@effective AS date)
                  AND (c.ends_on IS NULL OR c.ends_on>=CAST(@effective AS date))
                ORDER BY c.starts_on DESC,c.created_at DESC
              '''),
              parameters: {
                'company': company,
                'employee': selected.employee,
                'effective': effectiveFrom,
              },
            );
            final approved = contracts
                .where((row) => row[1] == 'approved' || row[1] == 'grandfathered')
                .toList();
            if (approved.length != 1) throw const OperationConflict();
            final contract = await cipher.decrypt(
              approved.single[0] as List<int>,
              company: company,
              employee: selected.employee,
            );
            final payFrequency = contract['pay_frequency'];
            final currency = contract['salary_currency'];
            final amount = contract['salary_amount'];
            if (!{'monthly', 'daily', 'hourly'}.contains(payFrequency) ||
                !{'LBP', 'USD'}.contains(currency) ||
                amount is! String ||
                contract['allowances'] is! List) {
              throw const OperationConflict();
            }
            salary = {
              'pay_basis': payFrequency,
              'base_lbp': currency == 'LBP' ? amount : 0,
              'base_usd': currency == 'USD' ? amount : 0,
              'transport_basis': 'monthly',
              'transport_lbp': 0,
              'transport_usd': 0,
              'food_basis': 'monthly',
              'food_lbp': 0,
              'food_usd': 0,
              'housing_basis': 'monthly',
              'housing_lbp': 0,
              'housing_usd': 0,
              'responsibility_basis': 'monthly',
              'responsibility_lbp': 0,
              'responsibility_usd': 0,
              'contract_pay_frequency': payFrequency,
              'contract_allowances': contract['allowances'],
            };
          }

          if (!{'monthly', 'daily', 'hourly'}.contains(salary['pay_basis'])) {
            throw const OperationConflict();
          }
          Object increase(Object? raw) {
            final value = raw is num
                ? raw.toDouble()
                : raw is String
                ? double.tryParse(raw)
                : null;
            if (value == null ||
                !value.isFinite ||
                value < 0 ||
                value > 1000000000000) {
              throw const OperationConflict();
            }
            final cents = (value * 100).round();
            if ((value * 100 - cents).abs() > 0.000001) {
              throw const OperationConflict();
            }
            final amount = BigInt.from(cents);
            final multiplier = BigInt.from(10000 + increaseBasisPoints);
            final raised =
                (amount * multiplier + BigInt.from(5000)) ~/ BigInt.from(10000);
            if (raised > BigInt.from(100000000000000)) {
              throw const OperationConflict();
            }
            return raised.toInt() / 100;
          }

          final raisedSalary = Map<String, dynamic>.from(salary)
            ..['base_lbp'] = increase(salary['base_lbp'] ?? 0)
            ..['base_usd'] = increase(salary['base_usd'] ?? 0);
          if ((raisedSalary['base_lbp'] as num) <= 0 &&
              (raisedSalary['base_usd'] as num) <= 0) {
            throw const OperationConflict();
          }
          final encrypted = await cipher.encrypt(
            raisedSalary,
            company: company,
            employee: selected.employee,
          );
          final compensationRows = await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_compensation(
                company_id,employee_id,effective_from,revision,payload_ciphertext,created_by)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                CAST(@effective AS date),1,@payload,CAST(@actor AS uuid))
              RETURNING id::text
            '''),
            parameters: {
              'company': company,
              'employee': selected.employee,
              'effective': effectiveFrom,
              'payload': encrypted,
              'actor': actor,
            },
          );
          final versionRows = await tx.execute(
            Sql.named('''
              UPDATE hr.employee SET version=version+1,updated_at=now()
              WHERE company_id=CAST(@company AS uuid)
                AND id=CAST(@employee AS uuid) AND version=@version
              RETURNING version
            '''),
            parameters: {
              'company': company,
              'employee': selected.employee,
              'version': selected.version,
            },
          );
          if (versionRows.isEmpty) throw const OperationConflict();
          final newVersion = versionRows.single[0] as int;
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_history(
                company_id,employee_id,user_id,action,version,changed_fields)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                CAST(@actor AS uuid),'compensation_changed',@version,
                ARRAY['compensation'])
            '''),
            parameters: {
              'company': company,
              'employee': selected.employee,
              'actor': actor,
              'version': newVersion,
            },
          );
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
              VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
                'employee.salary_increased',CAST(@employee AS uuid),
                CAST(@details AS jsonb))
            '''),
            parameters: {
              'company': company,
              'actor': actor,
              'employee': selected.employee,
              'details': jsonEncode({
                'effective_from': effectiveFrom,
                'increase_basis_points': increaseBasisPoints,
                'compensation_id': compensationRows.single[0],
              }),
            },
          );
          updated.add({
            'employee_id': selected.employee,
            'employee_version': newVersion,
            'compensation_id': compensationRows.single[0],
          });
        }
        return {
          'effective_from': effectiveFrom,
          'increase_basis_points': increaseBasisPoints,
          'updated_count': updated.length,
          'employees': updated,
        };
      },
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }
}
