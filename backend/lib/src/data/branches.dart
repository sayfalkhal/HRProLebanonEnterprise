import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class Branches {
  Branches(this.pool) : _operations = IdempotentOperations(pool);
  final Pool<void> pool;
  final IdempotentOperations _operations;

  static const _fields =
      'id::text, code, name_ar, name_en, name_fr, version, archived_at IS NOT NULL AS archived';

  Future<({List<Map<String, dynamic>> items, bool canManage})> list(
    String actor,
    String company,
  ) => pool.runTx((tx) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
    final allowed = await tx.execute(
      Sql.named("""
      SELECT hr.can_access(CAST(@company AS uuid),'branch.read')
        OR hr.can_access(CAST(@company AS uuid),'branch.manage')
        OR (hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
          AND (hr.can_access(CAST(@company AS uuid),'employee.read')
            OR hr.can_access(CAST(@company AS uuid),'employee.manage'))) AS can_view,
      hr.can_access(CAST(@company AS uuid),'branch.manage') AS can_manage,
      EXISTS (SELECT 1 FROM hr.branch b
        WHERE b.company_id=CAST(@company AS uuid) AND b.archived_at IS NULL
          AND (hr.can_access_branch(CAST(@company AS uuid),b.id,'branch.read')
            OR hr.can_access_branch(CAST(@company AS uuid),b.id,'branch.manage')
            OR (hr.can_access_branch(CAST(@company AS uuid),b.id,'employee.read_sensitive')
              AND (hr.can_access_branch(CAST(@company AS uuid),b.id,'employee.read')
                OR hr.can_access_branch(CAST(@company AS uuid),b.id,'employee.manage'))))
        AS can_view_branch
    """),
      parameters: {'company': company},
    );
    if (allowed.single[0] != true && allowed.single[2] != true) {
      throw const OperationDenied();
    }
    final rows = await tx.execute(
      Sql.named('''
      SELECT $_fields,
        archived_at IS NULL
          AND hr.can_access_branch(CAST(@company AS uuid),id,'employee.read_sensitive')
          AND (hr.can_access_branch(CAST(@company AS uuid),id,'employee.read')
            OR hr.can_access_branch(CAST(@company AS uuid),id,'employee.manage'))
          AS can_read_attendance,
        archived_at IS NULL
          AND hr.can_access_branch(CAST(@company AS uuid),id,'employee.manage')
          AND hr.can_access_branch(CAST(@company AS uuid),id,'employee.read_sensitive')
          AS can_manage_attendance
      FROM hr.branch WHERE company_id=CAST(@company AS uuid)
        AND (hr.can_access_branch(CAST(@company AS uuid),id,'branch.read')
          OR hr.can_access_branch(CAST(@company AS uuid),id,'branch.manage')
          OR (hr.can_access_branch(CAST(@company AS uuid),id,'employee.read_sensitive')
            AND (hr.can_access_branch(CAST(@company AS uuid),id,'employee.read')
              OR hr.can_access_branch(CAST(@company AS uuid),id,'employee.manage'))))
        ORDER BY archived_at IS NOT NULL,code
    '''),
      parameters: {'company': company},
    );
    return (
      items: rows.map((row) => row.toColumnMap()).toList(),
      canManage: allowed.single[1] as bool,
    );
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required Map<String, String> fields,
  }) => _operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'branch.manage',
    canonicalInput: jsonEncode(['create_branch', fields]),
    authorizationGate: AuthorizationGate(
      company: company,
      actorIds: [actor],
      mode: AuthorizationGateMode.exclusive,
    ),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
        INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
        VALUES(CAST(@company AS uuid),@code,@name_ar,@name_en,@name_fr)
        RETURNING $_fields
      '''),
        parameters: {'company': company, ...fields},
      );
      final current = rows.single.toColumnMap();
      await _audit(
        tx,
        actor,
        company,
        current['id'] as String,
        'branch.create',
        null,
        current,
      );
      return current;
    },
  );

  Future<Map<String, dynamic>> change({
    required String actor,
    required String company,
    required String branch,
    required String operation,
    required int version,
    Map<String, String>? fields,
  }) => _operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'branch.manage',
    canonicalInput: jsonEncode(['change_branch', branch, version, fields]),
    authorizationGate: AuthorizationGate(
      company: company,
      actorIds: [actor],
      mode: AuthorizationGateMode.exclusive,
    ),
    mutate: (tx) async {
      final key = {'id': branch, 'company': company, 'version': version};
      const condition = '''
        id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
          AND version=@version AND archived_at IS NULL
      ''';
      final previous = await tx.execute(
        Sql.named('SELECT $_fields FROM hr.branch WHERE $condition FOR UPDATE'),
        parameters: key,
      );
      if (previous.isEmpty) throw const OperationConflict();
      final archive = fields == null;
      final changes = archive
          ? 'archived_at=now()'
          : 'code=@code,name_ar=@name_ar,name_en=@name_en,name_fr=@name_fr';
      final rows = await tx.execute(
        Sql.named(
          'UPDATE hr.branch SET version=version+1,$changes WHERE $condition RETURNING $_fields',
        ),
        parameters: {...key, ...?fields},
      );
      final current = rows.single.toColumnMap();
      await _audit(
        tx,
        actor,
        company,
        branch,
        archive ? 'branch.archive' : 'branch.edit',
        previous.single.toColumnMap(),
        current,
      );
      return current;
    },
  );

  Future<void> _audit(
    Session tx,
    String actor,
    String company,
    String branch,
    String action,
    Map<String, dynamic>? previous,
    Map<String, dynamic> current,
  ) async {
    await tx.execute(
      Sql.named('''
      INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
      VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,CAST(@branch AS uuid),CAST(@details AS jsonb))
    '''),
      parameters: {
        'company': company,
        'actor': actor,
        'branch': branch,
        'action': action,
        'details': jsonEncode({'previous': previous, 'new': current}),
      },
    );
  }
}
