import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class EmployeeGroups {
  EmployeeGroups(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  static const _groupFields =
      'id::text,company_id::text,code,name_ar,name_en,name_fr,version,archived_at IS NOT NULL AS archived';
  static const _assignmentFields = '''
    id::text,company_id::text,employee_id::text,employee_group_id::text,
    group_code AS code,group_name_ar AS name_ar,group_name_en AS name_en,
    group_name_fr AS name_fr,membership_active,effective_from::text,
    employee_version,created_by::text,created_at::text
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
        SELECT $_groupFields FROM hr.employee_group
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
    canonicalInput: jsonEncode(['create_employee_group', fields]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_group(company_id,code,name_ar,name_en,name_fr)
          VALUES(CAST(@company AS uuid),@code,@name_ar,@name_en,@name_fr)
          RETURNING $_groupFields
        '''),
        parameters: {'company': company, ...fields},
      );
      final current = rows.single.toColumnMap();
      await _audit(tx, actor, company, current['id'] as String,
          'employee_group.create', null, current);
      return current;
    },
  );

  Future<Map<String, dynamic>> change({
    required String actor,
    required String company,
    required String employeeGroup,
    required String operation,
    required int version,
    Map<String, String>? fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'change_employee_group', employeeGroup, version, fields,
    ]),
    mutate: (tx) async {
      final key = {'id': employeeGroup, 'company': company, 'version': version};
      const condition = '''
        id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
          AND version=@version AND archived_at IS NULL
      ''';
      final previous = await tx.execute(
        Sql.named('SELECT $_groupFields FROM hr.employee_group WHERE $condition FOR UPDATE'),
        parameters: key,
      );
      if (previous.isEmpty) throw const OperationConflict();
      final archive = fields == null;
      final updates = archive
          ? 'archived_at=now()'
          : 'code=@code,name_ar=@name_ar,name_en=@name_en,name_fr=@name_fr';
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_group SET version=version+1,$updates
          WHERE $condition RETURNING $_groupFields
        '''),
        parameters: {...key, ...?fields},
      );
      final current = rows.single.toColumnMap();
      await _audit(tx, actor, company, employeeGroup,
          archive ? 'employee_group.archive' : 'employee_group.edit',
          previous.single.toColumnMap(), current);
      return current;
    },
  );

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
    String? employeeGroup,
    String? asOf,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'employee.read')
          OR hr.can_access(CAST(@company AS uuid),'employee.manage')
          OR hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read')
          OR hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage')
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (access.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT $_assignmentFields FROM hr.employee_group_assignment
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND (@group_id IS NULL OR employee_group_id=CAST(@group_id AS uuid))
          AND (@as_of IS NULL OR effective_from<=CAST(@as_of AS date))
        ORDER BY effective_from DESC,created_at DESC,id DESC
      '''),
      parameters: {
        'company': company, 'employee': employee, 'group_id': employeeGroup,
        'as_of': asOf,
      },
    );
    return rows.map((row) => row.toColumnMap()).toList();
  });

  Future<Map<String, dynamic>> setMembership({
    required String actor,
    required String company,
    required String employee,
    required String employeeGroup,
    required bool active,
    required String operation,
    required int version,
    required String effectiveFrom,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'employee.group.membership', employee, employeeGroup, active,
      version, effectiveFrom,
    ]),
    mutate: (tx) async {
      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT version,hire_date::text FROM hr.employee
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
            AND version=@version AND archived_at IS NULL FOR UPDATE
        '''),
        parameters: {'company': company, 'employee': employee, 'version': version},
      );
      if (employeeRows.isEmpty || effectiveFrom.compareTo(employeeRows.single[1] as String) < 0) {
        throw const OperationConflict();
      }
      final groupRows = await tx.execute(
        Sql.named('''
          SELECT id::text,code,name_ar,name_en,name_fr FROM hr.employee_group
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@group_id AS uuid)
            AND (@active=false OR archived_at IS NULL) FOR SHARE
        '''),
        parameters: {'company': company, 'group_id': employeeGroup, 'active': active},
      );
      if (groupRows.isEmpty) throw const OperationConflict();

      final prior = await tx.execute(
        Sql.named('''
          SELECT membership_active FROM hr.employee_group_assignment
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND employee_group_id=CAST(@group_id AS uuid)
            AND effective_from<CAST(@effective AS date)
          ORDER BY effective_from DESC,created_at DESC,id DESC LIMIT 1
        '''),
        parameters: {
          'company': company, 'employee': employee, 'group_id': employeeGroup,
          'effective': effectiveFrom,
        },
      );
      final wasActive = prior.isNotEmpty && prior.single[0] == true;
      if (wasActive == active) throw const OperationConflict();

      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
            AND version=@version AND archived_at IS NULL RETURNING version
        '''),
        parameters: {'company': company, 'employee': employee, 'version': version},
      );
      if (updated.isEmpty) throw const OperationConflict();
      final nextVersion = updated.single[0] as int;
      final group = groupRows.single.toColumnMap();
      final inserted = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_group_assignment(
            company_id,employee_id,employee_group_id,group_code,group_name_ar,
            group_name_en,group_name_fr,membership_active,effective_from,
            employee_version,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@group_id AS uuid),
            @code,@name_ar,@name_en,@name_fr,@active,CAST(@effective AS date),
            @version,CAST(@actor AS uuid))
          RETURNING $_assignmentFields
        '''),
        parameters: {
          'company': company, 'employee': employee, 'group_id': employeeGroup,
          'code': group['code'], 'name_ar': group['name_ar'],
          'name_en': group['name_en'], 'name_fr': group['name_fr'],
          'active': active, 'effective': effectiveFrom, 'version': nextVersion,
          'actor': actor,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_history(
            company_id,employee_id,user_id,action,version,changed_fields)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
            'updated',@version,ARRAY['employee_group_assignment'])
        '''),
        parameters: {
          'company': company, 'employee': employee, 'actor': actor,
          'version': nextVersion,
        },
      );
      final assignment = inserted.single.toColumnMap();
      await _audit(tx, actor, company, employee,
          active ? 'employee.group.joined' : 'employee.group.left', null, assignment);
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
    Session tx, String actor, String company, String resource, String action,
    Map<String, dynamic>? previous, Map<String, dynamic> current,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@resource AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company, 'actor': actor, 'action': action,
        'resource': resource,
        'details': jsonEncode({'previous': previous, 'new': current}),
      },
    );
  }
}
