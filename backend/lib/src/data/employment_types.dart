import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class EmploymentTypes {
  EmploymentTypes(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  static const _employmentTypeFields =
      'id::text,company_id::text,code,classification,name_ar,name_en,name_fr,version,archived_at IS NOT NULL AS archived';
  static const _assignmentFields = '''
    id::text,company_id::text,employee_id::text,employment_type_id::text,type_code AS code,classification,
    name_ar,name_en,name_fr,effective_from::text,employee_version,created_at::text
  ''';

  Future<({List<Map<String, dynamic>> items, bool canManage})> list(
    String actor,
    String company,
  ) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'employee.read')
          OR hr.can_access(CAST(@company AS uuid),'employee.manage'),
          hr.can_access(CAST(@company AS uuid),'employee.manage')
      '''),
      parameters: {'company': company},
    );
    if (access.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT $_employmentTypeFields FROM hr.employment_type
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY archived_at IS NOT NULL,code
      '''),
      parameters: {'company': company},
    );
    return (
      items: rows.map((row) => row.toColumnMap()).toList(),
      canManage: access.single[1] == true,
    );
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required Map<String, String> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['create_employment_type', fields]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employment_type(company_id,code,classification,name_ar,name_en,name_fr)
          VALUES(CAST(@company AS uuid),@code,@classification,@name_ar,@name_en,@name_fr)
          RETURNING $_employmentTypeFields
        '''),
        parameters: {'company': company, ...fields},
      );
      final current = rows.single.toColumnMap();
      await _audit(
        tx,
        actor,
        company,
        current['id'] as String,
        'employment_type.create',
        null,
        current,
      );
      return current;
    },
  );

  Future<Map<String, dynamic>> change({
    required String actor,
    required String company,
    required String employmentType,
    required String operation,
    required int version,
    Map<String, String>? fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'change_employment_type',
      employmentType,
      version,
      fields,
    ]),
    mutate: (tx) async {
      final key = {
        'id': employmentType,
        'company': company,
        'version': version,
      };
      const condition = '''
        id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
          AND version=@version AND archived_at IS NULL
      ''';
      final previous = await tx.execute(
        Sql.named(
          'SELECT $_employmentTypeFields FROM hr.employment_type WHERE $condition FOR UPDATE',
        ),
        parameters: key,
      );
      if (previous.isEmpty) throw const OperationConflict();
      final archive = fields == null;
      final updates = archive
          ? 'archived_at=now()'
          : 'code=@code,classification=@classification,name_ar=@name_ar,name_en=@name_en,name_fr=@name_fr';
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.employment_type SET version=version+1,$updates
          WHERE $condition RETURNING $_employmentTypeFields
        '''),
        parameters: {...key, ...?fields},
      );
      final current = rows.single.toColumnMap();
      await _audit(
        tx,
        actor,
        company,
        employmentType,
        archive ? 'employment_type.archive' : 'employment_type.edit',
        previous.single.toColumnMap(),
        current,
      );
      return current;
    },
  );

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final permitted = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'employee.read')
          OR hr.can_access(CAST(@company AS uuid),'employee.manage')
      '''),
      parameters: {'company': company},
    );
    if (permitted.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT $_assignmentFields FROM hr.employee_employment_type_assignment
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
        ORDER BY effective_from DESC,created_at DESC
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return rows.map((row) => row.toColumnMap()).toList();
  });

  Future<Map<String, dynamic>> assign({
    required String actor,
    required String company,
    required String employee,
    required String employmentType,
    required String operation,
    required int version,
    required String effectiveFrom,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'employee.employment_type.assign',
      employee,
      employmentType,
      version,
      effectiveFrom,
    ]),
    mutate: (tx) async {
      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT version,hire_date::text FROM hr.employee
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
            AND version=@version AND archived_at IS NULL
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': version,
        },
      );
      if (employeeRows.isEmpty) throw const OperationConflict();
      // Employment type history begins no earlier than the employee's hire
      // date. Validate this while holding the employee row lock so the
      // assignment and employee version remain one atomic decision.
      final hireDate = employeeRows.single[1] as String;
      if (effectiveFrom.compareTo(hireDate) < 0) {
        throw const OperationConflict();
      }
      final typeRows = await tx.execute(
        Sql.named('''
          SELECT id::text,code,classification,name_ar,name_en,name_fr FROM hr.employment_type
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employment_type AS uuid)
            AND archived_at IS NULL
          FOR SHARE
        '''),
        parameters: {'company': company, 'employment_type': employmentType},
      );
      if (typeRows.isEmpty) throw const OperationConflict();

      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
            AND version=@version AND archived_at IS NULL
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': version,
        },
      );
      if (updated.isEmpty) throw const OperationConflict();
      final nextVersion = updated.single[0] as int;
      final typeRecord = typeRows.single.toColumnMap();
      final inserted = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_employment_type_assignment(
            company_id,employee_id,employment_type_id,type_code,classification,name_ar,name_en,name_fr,
            effective_from,employee_version,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@employment_type AS uuid),
            @code,@classification,@name_ar,@name_en,@name_fr,CAST(@effective AS date),@version,
            CAST(@actor AS uuid))
          RETURNING $_assignmentFields
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'employment_type': employmentType,
          'code': typeRecord['code'],
          'classification': typeRecord['classification'],
          'name_ar': typeRecord['name_ar'],
          'name_en': typeRecord['name_en'],
          'name_fr': typeRecord['name_fr'],
          'effective': effectiveFrom,
          'version': nextVersion,
          'actor': actor,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_history(
            company_id,employee_id,user_id,action,version,changed_fields)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
            'updated',@version,ARRAY['employee_employment_type_assignment'])
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'actor': actor,
          'version': nextVersion,
        },
      );
      final assignment = inserted.single.toColumnMap();
      await _audit(
        tx,
        actor,
        company,
        employee,
        'employee.employment_type_assigned',
        null,
        assignment,
      );
      return assignment;
    },
  );

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _audit(
    Session tx,
    String actor,
    String company,
    String resource,
    String action,
    Map<String, dynamic>? previous,
    Map<String, dynamic> current,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@resource AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'action': action,
        'resource': resource,
        'details': jsonEncode({'previous': previous, 'new': current}),
      },
    );
  }
}
