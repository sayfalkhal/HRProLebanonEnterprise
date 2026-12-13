import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class JobTitles {
  JobTitles(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  static const _titleFields =
      'id::text,company_id::text,code,name_ar,name_en,name_fr,version,archived_at IS NOT NULL AS archived';
  static const _assignmentFields = '''
    id::text,company_id::text,employee_id::text,job_title_id::text,title_code,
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
        SELECT $_titleFields FROM hr.job_title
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
    canonicalInput: jsonEncode(['create_job_title', fields]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.job_title(company_id,code,name_ar,name_en,name_fr)
          VALUES(CAST(@company AS uuid),@code,@name_ar,@name_en,@name_fr)
          RETURNING $_titleFields
        '''),
        parameters: {'company': company, ...fields},
      );
      final current = rows.single.toColumnMap();
      await _audit(
        tx,
        actor,
        company,
        current['id'] as String,
        'job_title.create',
        null,
        current,
      );
      return current;
    },
  );

  Future<Map<String, dynamic>> change({
    required String actor,
    required String company,
    required String title,
    required String operation,
    required int version,
    Map<String, String>? fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['change_job_title', title, version, fields]),
    mutate: (tx) async {
      final key = {'id': title, 'company': company, 'version': version};
      const condition = '''
        id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
          AND version=@version AND archived_at IS NULL
      ''';
      final previous = await tx.execute(
        Sql.named('SELECT $_titleFields FROM hr.job_title WHERE $condition FOR UPDATE'),
        parameters: key,
      );
      if (previous.isEmpty) throw const OperationConflict();
      final archive = fields == null;
      final updates = archive
          ? 'archived_at=now()'
          : 'code=@code,name_ar=@name_ar,name_en=@name_en,name_fr=@name_fr';
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.job_title SET version=version+1,$updates
          WHERE $condition RETURNING $_titleFields
        '''),
        parameters: {...key, ...?fields},
      );
      final current = rows.single.toColumnMap();
      await _audit(
        tx,
        actor,
        company,
        title,
        archive ? 'job_title.archive' : 'job_title.edit',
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
        SELECT hr.employee_has_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read')
          OR hr.employee_has_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage')
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (permitted.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT $_assignmentFields FROM hr.employee_job_title_assignment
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
    required String title,
    required String operation,
    required int version,
    required String effectiveFrom,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage'],
    canonicalInput: jsonEncode([
      'employee.job_title.assign',
      employee,
      title,
      version,
      effectiveFrom,
    ]),
    mutate: (tx) async {
      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT version FROM hr.employee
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
      final titleRows = await tx.execute(
        Sql.named('''
          SELECT id::text,code,name_ar,name_en,name_fr FROM hr.job_title
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@title AS uuid)
            AND archived_at IS NULL
          FOR SHARE
        '''),
        parameters: {'company': company, 'title': title},
      );
      if (titleRows.isEmpty) throw const OperationConflict();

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
      final titleRecord = titleRows.single.toColumnMap();
      final inserted = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_job_title_assignment(
            company_id,employee_id,job_title_id,title_code,name_ar,name_en,name_fr,
            effective_from,employee_version,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@title AS uuid),
            @code,@name_ar,@name_en,@name_fr,CAST(@effective AS date),@version,
            CAST(@actor AS uuid))
          RETURNING $_assignmentFields
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'title': title,
          'code': titleRecord['code'],
          'name_ar': titleRecord['name_ar'],
          'name_en': titleRecord['name_en'],
          'name_fr': titleRecord['name_fr'],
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
            'updated',@version,ARRAY['job_title_assignment'])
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
        'employee.job_title_assigned',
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
