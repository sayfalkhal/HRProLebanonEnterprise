import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class OrganizationUnits {
  OrganizationUnits(this.pool) : operations = IdempotentOperations(pool);
  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<
    ({
      List<Map<String, dynamic>> items,
      List<Map<String, dynamic>> branches,
      bool canManage,
    })
  >
  list(String actor, String company) => pool.runTx((tx) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
    final access = await tx.execute(
      Sql.named("""
      SELECT hr.can_access(CAST(@company AS uuid),'organization.read')
        OR hr.can_access(CAST(@company AS uuid),'organization.manage')
        OR EXISTS (SELECT 1 FROM hr.branch b
          WHERE b.company_id=CAST(@company AS uuid) AND b.archived_at IS NULL
            AND (hr.can_access_branch(CAST(@company AS uuid),b.id,'organization.read')
              OR hr.can_access_branch(CAST(@company AS uuid),b.id,'organization.manage'))),
        hr.can_access(CAST(@company AS uuid),'organization.manage')
    """),
      parameters: {'company': company},
    );
    if (access.single[0] != true) throw const OperationDenied();

    final rows = await tx.execute(
      Sql.named("""
      WITH RECURSIVE tree AS (
        SELECT u.id,u.company_id,u.branch_id,u.parent_id,u.kind,u.code,u.name_ar,u.name_en,u.name_fr,
          u.version,u.archived_at,0 AS depth,ARRAY[u.code]::text[] AS sort_path
        FROM hr.organization_unit u WHERE u.company_id=CAST(@company AS uuid)
          AND u.parent_id IS NULL AND (
            (u.branch_id IS NULL AND (
              hr.can_access(CAST(@company AS uuid),'organization.read')
              OR hr.can_access(CAST(@company AS uuid),'organization.manage')
            )) OR (u.branch_id IS NOT NULL AND (
              hr.can_access_branch(CAST(@company AS uuid),u.branch_id,'organization.read')
              OR hr.can_access_branch(CAST(@company AS uuid),u.branch_id,'organization.manage')
            )))
        UNION ALL
        SELECT child.id,child.company_id,child.branch_id,child.parent_id,child.kind,child.code,
          child.name_ar,child.name_en,child.name_fr,child.version,child.archived_at,t.depth+1,
          t.sort_path||child.code
        FROM hr.organization_unit child JOIN tree t ON child.parent_id=t.id
        WHERE child.company_id=CAST(@company AS uuid) AND (
          (child.branch_id IS NULL AND (
            hr.can_access(CAST(@company AS uuid),'organization.read')
            OR hr.can_access(CAST(@company AS uuid),'organization.manage')
          )) OR (child.branch_id IS NOT NULL AND (
            hr.can_access_branch(CAST(@company AS uuid),child.branch_id,'organization.read')
            OR hr.can_access_branch(CAST(@company AS uuid),child.branch_id,'organization.manage')
          )))
      )
      SELECT t.id::text,t.company_id::text,t.branch_id::text,t.parent_id::text,t.kind,t.code,
        t.name_ar,t.name_en,t.name_fr,t.version,t.archived_at IS NOT NULL AS archived,t.depth,
        parent.code AS parent_code,branch.code AS branch_code
      FROM tree t LEFT JOIN hr.organization_unit parent ON parent.id=t.parent_id
      LEFT JOIN hr.branch branch ON branch.id=t.branch_id
      ORDER BY t.sort_path
    """),
      parameters: {'company': company},
    );
    final branches = await tx.execute(
      Sql.named("""
      SELECT id::text,code,name_ar,name_en,name_fr FROM hr.branch
      WHERE company_id=CAST(@company AS uuid) AND archived_at IS NULL
        AND (hr.can_access_branch(CAST(@company AS uuid),id,'branch.read')
          OR hr.can_access_branch(CAST(@company AS uuid),id,'branch.manage')
          OR hr.can_access_branch(CAST(@company AS uuid),id,'organization.read')
          OR hr.can_access_branch(CAST(@company AS uuid),id,'organization.manage'))
      ORDER BY code
    """),
      parameters: {'company': company},
    );
    return (
      items: rows.map((row) => row.toColumnMap()).toList(),
      branches: branches.map((row) => row.toColumnMap()).toList(),
      canManage: access.single[1] as bool,
    );
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required Map<String, dynamic> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'organization.manage',
    canonicalInput: jsonEncode(['create_organization_unit', fields]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named("""
        INSERT INTO hr.organization_unit(company_id,branch_id,parent_id,kind,code,name_ar,name_en,name_fr)
        VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@parent AS uuid),
          @kind,@code,@name_ar,@name_en,@name_fr)
        RETURNING id::text,company_id::text,branch_id::text,parent_id::text,kind,code,name_ar,name_en,name_fr,
          version,archived_at IS NOT NULL AS archived,0 AS depth,NULL::text AS parent_code,NULL::text AS branch_code
      """),
        parameters: {'company': company, ..._parameters(fields)},
      );
      final row = rows.single.toColumnMap();
      await _audit(tx, actor, company, row, 'organization.create', null);
      return row;
    },
  );

  Future<Map<String, dynamic>> change({
    required String actor,
    required String company,
    required String unit,
    required String operation,
    required int version,
    Map<String, dynamic>? fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'organization.manage',
    canonicalInput: jsonEncode([
      'change_organization_unit',
      unit,
      version,
      fields,
    ]),
    mutate: (tx) async {
      final key = {'id': unit, 'company': company, 'version': version};
      final prior = await tx.execute(
        Sql.named("""
        SELECT id::text,company_id::text,branch_id::text,parent_id::text,kind,code,name_ar,name_en,name_fr,
          version,archived_at IS NOT NULL AS archived
        FROM hr.organization_unit WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
          AND version=@version AND archived_at IS NULL FOR UPDATE
      """),
        parameters: key,
      );
      if (prior.isEmpty) throw const OperationConflict();
      final archived = fields == null;
      final updates = archived
          ? 'archived_at=now()'
          : 'branch_id=CAST(@branch AS uuid),parent_id=CAST(@parent AS uuid),kind=@kind,code=@code,name_ar=@name_ar,name_en=@name_en,name_fr=@name_fr';
      final rows = await tx.execute(
        Sql.named("""
        UPDATE hr.organization_unit SET version=version+1,$updates
        WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid) AND version=@version
        RETURNING id::text,company_id::text,branch_id::text,parent_id::text,kind,code,name_ar,name_en,name_fr,
          version,archived_at IS NOT NULL AS archived,0 AS depth,NULL::text AS parent_code,NULL::text AS branch_code
      """),
        parameters: {...key, ...?fields == null ? null : _parameters(fields)},
      );
      final row = rows.single.toColumnMap();
      await _audit(
        tx,
        actor,
        company,
        row,
        archived ? 'organization.archive' : 'organization.edit',
        prior.single.toColumnMap(),
      );
      return row;
    },
  );

  Map<String, dynamic> _parameters(Map<String, dynamic> fields) => {
    'branch': fields['branch_id'],
    'parent': fields['parent_id'],
    for (final key in ['kind', 'code', 'name_ar', 'name_en', 'name_fr'])
      key: fields[key],
  };

  Future<void> _audit(
    Session tx,
    String actor,
    String company,
    Map<String, dynamic> current,
    String action,
    Map<String, dynamic>? previous,
  ) async {
    await tx.execute(
      Sql.named("""
      INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
      VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,CAST(@id AS uuid),
        CAST(@details AS jsonb))
    """),
      parameters: {
        'company': company,
        'actor': actor,
        'id': current['id'],
        'action': action,
        'details': jsonEncode({'previous': previous, 'new': current}),
      },
    );
  }
}
