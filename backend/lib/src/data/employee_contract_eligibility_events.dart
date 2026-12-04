import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class EmployeeContractEligibilityEvents {
  EmployeeContractEligibilityEvents(this.pool)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String employee,
    required String contract,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _authorize(tx, company, employee, 'employee.read_sensitive');
    final contractRows = await tx.execute(
      Sql.named('''
        SELECT starts_on::text,ends_on::text
        FROM hr.employee_contract
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND id=CAST(@contract AS uuid)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'contract': contract,
      },
    );
    if (contractRows.isEmpty) throw const OperationConflict();
    final rows = await tx.execute(
      Sql.named('''
        SELECT id,event_version,effective_on::text,eligibility,
          actor_id::text,recorded_at::text
        FROM hr.employee_contract_eligibility_event
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND contract_id=CAST(@contract AS uuid)
        ORDER BY event_version
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'contract': contract,
      },
    );
    return {
      'contract_id': contract,
      'version': rows.isEmpty ? 0 : rows.last[1],
      'events': [
        for (final row in rows)
          {
            'id': row[0],
            'event_version': row[1],
            'effective_on': row[2],
            'eligibility': row[3],
            'actor_id': row[4],
            'recorded_at': row[5],
          },
      ],
    };
  });

  Future<Map<String, dynamic>> append({
    required String actor,
    required String company,
    required String employee,
    required String contract,
    required String operation,
    required int expectedVersion,
    required String effectiveOn,
    required String eligibility,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.contract_eligibility.append',
      employee,
      contract,
      expectedVersion,
      effectiveOn,
      eligibility,
    ]),
    mutate: (tx) async {
      await _actor(tx, actor);
      final contractRows = await tx.execute(
        Sql.named('''
          SELECT c.starts_on::text,c.ends_on::text,e.archived_at
          FROM hr.employee_contract c
          JOIN hr.employee e
            ON e.company_id=c.company_id AND e.id=c.employee_id
          WHERE c.company_id=CAST(@company AS uuid)
            AND c.employee_id=CAST(@employee AS uuid)
            AND c.id=CAST(@contract AS uuid)
          FOR UPDATE OF c,e
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
        },
      );
      if (contractRows.isEmpty || contractRows.single[2] != null) {
        throw const OperationConflict();
      }
      final startsOn = contractRows.single[0] as String;
      final endsOn = contractRows.single[1] as String?;
      if (effectiveOn.compareTo(startsOn) < 0 ||
          (endsOn != null && effectiveOn.compareTo(endsOn) > 0)) {
        throw const FormatException('Contract eligibility date outside term');
      }
      final latest = await tx.execute(
        Sql.named('''
          SELECT event_version,effective_on::text
          FROM hr.employee_contract_eligibility_event
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND contract_id=CAST(@contract AS uuid)
          ORDER BY event_version DESC LIMIT 1
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
        },
      );
      final currentVersion = latest.isEmpty ? 0 : latest.single[0] as int;
      final latestEffectiveOn = latest.isEmpty ? null : latest.single[1] as String;
      if (expectedVersion != currentVersion ||
          (latestEffectiveOn != null && effectiveOn.compareTo(latestEffectiveOn) <= 0)) {
        throw const OperationConflict();
      }
      final version = currentVersion + 1;
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_eligibility_event(
            company_id,employee_id,contract_id,event_version,effective_on,
            eligibility,operation_id,actor_id)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@contract AS uuid),@version,CAST(@effective_on AS date),
            @eligibility,CAST(@operation AS uuid),CAST(@actor AS uuid))
          RETURNING id,recorded_at::text
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'version': version,
          'effective_on': effectiveOn,
          'eligibility': eligibility,
          'operation': operation,
          'actor': actor,
        },
      );
      final eventId = rows.single[0] as int;
      final recordedAt = rows.single[1] as String;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            'employee.contract_eligibility_recorded',CAST(@contract AS uuid),
            CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'contract': contract,
          'details': jsonEncode({
            'employee_id': employee,
            'event_id': eventId,
            'event_version': version,
            'effective_on': effectiveOn,
            'eligibility': eligibility,
          }),
        },
      );
      return {
        'event': {
          'id': eventId,
          'contract_id': contract,
          'event_version': version,
          'effective_on': effectiveOn,
          'eligibility': eligibility,
          'actor_id': actor,
          'recorded_at': recordedAt,
        },
        'version': version,
      };
    },
  );

  Future<void> _actor(Session tx, String actor) async {
    final rows = await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
    if (rows.isEmpty) throw const OperationDenied();
  }

  Future<void> _authorize(
    Session tx,
    String company,
    String employee,
    String permission,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.employee_has_access(
          CAST(@company AS uuid),CAST(@employee AS uuid),@permission)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'permission': permission,
      },
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }
}
