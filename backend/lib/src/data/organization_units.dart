import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class OrganizationSubtreeTooLarge implements Exception {
  const OrganizationSubtreeTooLarge();
}

final class OrganizationSubtreeHasCurrentAssignments implements Exception {
  const OrganizationSubtreeHasCurrentAssignments();
}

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
      await _lockTree(tx, company);
      await _lockActiveBranches(tx, company, [fields['branch_id'] as String?]);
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
  }) {
    final canonicalFields = _canonicalFields(fields);
    final moveRequested = fields?.containsKey('source_branch_id') == true ||
        fields?.containsKey('subtree_versions') == true;
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'organization.manage',
      canonicalInput: jsonEncode([
        'change_organization_unit',
        moveRequested ? unit.toLowerCase() : unit,
        version,
        canonicalFields,
      ]),
      mutate: (tx) async {
        await _lockTree(tx, company);
        final key = {'id': unit, 'company': company, 'version': version};
        if (fields == null) {
          final prior = await tx.execute(
            Sql.named('''
              SELECT id::text,company_id::text,branch_id::text,parent_id::text,
                kind,code,name_ar,name_en,name_fr,version,
                archived_at IS NOT NULL AS archived
              FROM hr.organization_unit
              WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
                AND version=@version AND archived_at IS NULL
              FOR UPDATE
            '''),
            parameters: key,
          );
          if (prior.isEmpty) throw const OperationConflict();
          final rows = await tx.execute(
            Sql.named('''
              UPDATE hr.organization_unit SET archived_at=now(),version=version+1
              WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
                AND version=@version
              RETURNING id::text,company_id::text,branch_id::text,parent_id::text,
                kind,code,name_ar,name_en,name_fr,version,
                archived_at IS NOT NULL AS archived,0 AS depth,
                NULL::text AS parent_code,NULL::text AS branch_code
            '''),
            parameters: key,
          );
          if (rows.isEmpty) throw const OperationConflict();
          final record = rows.single.toColumnMap();
          await _audit(
            tx,
            actor,
            company,
            record,
            'organization.archive',
            prior.single.toColumnMap(),
          );
          return record;
        }

        final currentRows = await tx.execute(
          Sql.named('''
            SELECT id::text,company_id::text,branch_id::text,parent_id::text,
              kind,code,name_ar,name_en,name_fr,version,
              archived_at IS NOT NULL AS archived
            FROM hr.organization_unit
            WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
              AND version=@version AND archived_at IS NULL
          '''),
          parameters: key,
        );
        if (currentRows.isEmpty) throw const OperationConflict();
        final current = currentRows.single.toColumnMap();
        final sourceBranch = current['branch_id'] as String?;
        final destinationBranch = fields['branch_id'] as String?;
        final isMove = sourceBranch != destinationBranch;
        final hasMoveFields = fields.containsKey('source_branch_id') ||
            fields.containsKey('subtree_versions');
        if (isMove) {
          return _moveSubtree(
            tx,
            actor: actor,
            company: company,
            root: unit,
            expectedVersion: version,
            current: current,
            fields: fields,
          );
        }
        if (hasMoveFields) throw const OperationConflict();
        await _lockActiveBranches(tx, company, [sourceBranch, destinationBranch]);

        final prior = await tx.execute(
          Sql.named('''
            SELECT id::text,company_id::text,branch_id::text,parent_id::text,
              kind,code,name_ar,name_en,name_fr,version,
              archived_at IS NOT NULL AS archived
            FROM hr.organization_unit
            WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
              AND version=@version AND archived_at IS NULL
            FOR UPDATE
          '''),
          parameters: key,
        );
        if (prior.isEmpty) throw const OperationConflict();
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.organization_unit SET version=version+1,
              branch_id=CAST(@branch AS uuid),parent_id=CAST(@parent AS uuid),
              kind=@kind,code=@code,name_ar=@name_ar,name_en=@name_en,name_fr=@name_fr
            WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
              AND version=@version
            RETURNING id::text,company_id::text,branch_id::text,parent_id::text,
              kind,code,name_ar,name_en,name_fr,version,
              archived_at IS NOT NULL AS archived,0 AS depth,
              NULL::text AS parent_code,NULL::text AS branch_code
          '''),
          parameters: {...key, ..._parameters(fields)},
        );
        if (rows.isEmpty) throw const OperationConflict();
        final record = rows.single.toColumnMap();
        await _audit(
          tx,
          actor,
          company,
          record,
          'organization.edit',
          prior.single.toColumnMap(),
        );
        return record;
      },
    );
  }

  Future<Map<String, dynamic>> _moveSubtree(
    Session tx, {
    required String actor,
    required String company,
    required String root,
    required int expectedVersion,
    required Map<String, dynamic> current,
    required Map<String, dynamic> fields,
  }) async {
    if (!fields.containsKey('source_branch_id') ||
        !fields.containsKey('subtree_versions') ||
        fields['_branch_id_provided'] != true ||
        fields['_parent_id_provided'] != true) {
      throw const OperationConflict();
    }
    final sourceBranch = current['branch_id'] as String?;
    final rawDestination = fields['branch_id'] as String?;
    final rawSource = fields['source_branch_id'] as String?;
    final rawParent = fields['parent_id'] as String?;
    final destinationBranch = rawDestination?.toLowerCase();
    final requestedSource = rawSource?.toLowerCase();
    final parent = rawParent?.toLowerCase();
    if (requestedSource != sourceBranch ||
        sourceBranch == destinationBranch) {
      throw const OperationConflict();
    }
    final subtreeVersions = fields['subtree_versions'] as Map<String, int>;

    await _lockActiveBranches(tx, company, [sourceBranch, destinationBranch]);

    final initialSubtree = await _readSubtree(tx, company, root);
    if (initialSubtree.isEmpty) throw const OperationConflict();
    if (initialSubtree.length > 10001) {
      throw const OrganizationSubtreeTooLarge();
    }
    if (initialSubtree.any((row) => (row['depth'] as int) > 3)) {
      throw const OperationConflict();
    }
    final initialIds = initialSubtree
        .map((row) => row['id'] as String)
        .toList()
      ..sort();
    if (initialIds.toSet().length != initialIds.length) {
      throw const OperationConflict();
    }
    final lockIds = <String>{
      ...initialIds,
      if (parent != null) parent,
    }.toList()..sort();
    final locked = await tx.execute(
      Sql.named('''
        SELECT id::text,company_id::text,branch_id::text,parent_id::text,
          kind,code,name_ar,name_en,name_fr,version,archived_at IS NOT NULL AS archived
        FROM hr.organization_unit
        WHERE company_id=CAST(@company AS uuid)
          AND id=ANY(CAST(@ids AS uuid[]))
        ORDER BY id
        FOR UPDATE
      '''),
      parameters: {'company': company, 'ids': lockIds},
    );
    if (locked.length != lockIds.length) throw const OperationConflict();
    final lockedById = {
      for (final row in locked)
        row[0] as String: row.toColumnMap(),
    };

    final lockedSubtree = await _readSubtree(tx, company, root);
    if (lockedSubtree.length != initialSubtree.length ||
        lockedSubtree.length > 10001) {
      if (lockedSubtree.length > 10001) {
        throw const OrganizationSubtreeTooLarge();
      }
      throw const OperationConflict();
    }
    if (lockedSubtree.any((row) => (row['depth'] as int) > 3)) {
      throw const OperationConflict();
    }
    final lockedIds = lockedSubtree
        .map((row) => row['id'] as String)
        .toList()
      ..sort();
    if (!_sameIds(initialIds, lockedIds) ||
        !_sameIds(initialIds, lockIds.where((id) => id != parent).toList()..sort())) {
      throw const OperationConflict();
    }
    final rootRow = lockedById[root.toLowerCase()];
    if (rootRow == null ||
        rootRow['version'] != expectedVersion ||
        rootRow['archived'] == true ||
        rootRow['branch_id'] != sourceBranch) {
      throw const OperationConflict();
    }
    final rootKind = rootRow['kind'] as String;
    final subtreeIds = lockedIds.toSet();
    for (final row in lockedSubtree) {
      if (row['branch_id'] != sourceBranch || row['cycle'] == true) {
        throw const OperationConflict();
      }
      final id = row['id'] as String;
      if (id == root.toLowerCase()) continue;
      final expected = subtreeVersions[id];
      if (expected == null || row['version'] != expected) {
        throw const OperationConflict();
      }
    }
    if (subtreeVersions.length != lockedSubtree.length - 1) {
      throw const OperationConflict();
    }
    for (final id in subtreeVersions.keys) {
      if (!subtreeIds.contains(id)) throw const OperationConflict();
    }

    if (parent == null) {
      if (rootKind == 'section' || rootKind == 'team') {
        throw const OperationConflict();
      }
    } else {
      if (subtreeIds.contains(parent)) throw const OperationConflict();
      final parentRow = lockedById[parent];
      if (parentRow == null ||
          parentRow['archived'] == true ||
          parentRow['branch_id'] != destinationBranch ||
          !_parentKindAllows(rootKind, parentRow['kind'] as String)) {
        throw const OperationConflict();
      }
    }

    final ordered = lockedSubtree.toList()
      ..sort((left, right) =>
          (left['id'] as String).compareTo(right['id'] as String));
    final ids = ordered.map((row) => row['id'] as String).toList();
    final versions = ordered.map((row) => row['version'] as int).toList();
    final assignments = await tx.execute(
      Sql.named('''
        SELECT hr.organization_subtree_has_current_assignments(
          CAST(@company AS uuid),CAST(@ids AS uuid[]))
      '''),
      parameters: {'company': company, 'ids': ids},
    );
    if (assignments.single[0] == true) {
      throw const OrganizationSubtreeHasCurrentAssignments();
    }
    final updated = await tx.execute(
      Sql.named('''
        WITH expected(id,version) AS (
          SELECT * FROM unnest(CAST(@ids AS uuid[]),CAST(@versions AS integer[]))
        )
        UPDATE hr.organization_unit unit SET
          branch_id=CAST(@destination AS uuid),
          parent_id=CASE WHEN unit.id=CAST(@root AS uuid)
            THEN CAST(@parent AS uuid) ELSE unit.parent_id END,
          version=unit.version+1
        FROM expected
        WHERE unit.company_id=CAST(@company AS uuid)
          AND unit.id=expected.id AND unit.version=expected.version
        RETURNING unit.id::text,unit.company_id::text,unit.branch_id::text,
          unit.parent_id::text,unit.kind,unit.code,unit.name_ar,unit.name_en,
          unit.name_fr,unit.version,unit.archived_at IS NOT NULL AS archived,
          0 AS depth,NULL::text AS parent_code,NULL::text AS branch_code
      '''),
      parameters: {
        'ids': ids,
        'versions': versions,
        'destination': destinationBranch,
        'root': root,
        'parent': parent,
        'company': company,
      },
    );
    if (updated.length != ordered.length) throw const OperationConflict();
    final responseRows = <String, Map<String, dynamic>>{};
    for (final row in updated) {
      final record = row.toColumnMap();
      final id = record['id'] as String;
      responseRows[id] = record;
      await _audit(
        tx,
        actor,
        company,
        record,
        'organization.subtree_moved',
        lockedById[id],
      );
    }
    final result = responseRows[root.toLowerCase()];
    if (result == null) throw const OperationConflict();
    return result;
  }

  Future<List<Map<String, dynamic>>> _readSubtree(
    Session tx,
    String company,
    String root,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        WITH RECURSIVE tree AS (
          SELECT unit.id,unit.company_id,unit.branch_id,unit.parent_id,unit.kind,
            unit.code,unit.name_ar,unit.name_en,unit.name_fr,unit.version,
            unit.archived_at IS NOT NULL AS archived,0 AS depth,
            ARRAY[unit.id]::uuid[] AS path,false AS cycle
          FROM hr.organization_unit unit
          WHERE unit.company_id=CAST(@company AS uuid)
            AND unit.id=CAST(@root AS uuid)
          UNION ALL
          SELECT child.id,child.company_id,child.branch_id,child.parent_id,
            child.kind,child.code,child.name_ar,child.name_en,child.name_fr,
            child.version,child.archived_at IS NOT NULL AS archived,
            tree.depth+1 AS depth,
            tree.path||child.id,child.id=ANY(tree.path) AS cycle
          FROM tree
          JOIN hr.organization_unit child ON child.company_id=tree.company_id
            AND child.parent_id=tree.id
          WHERE NOT tree.cycle AND tree.depth<4
        )
        SELECT id::text,company_id::text,branch_id::text,parent_id::text,
          kind,code,name_ar,name_en,name_fr,version,archived,depth,cycle
        FROM tree
        ORDER BY id
        LIMIT 10002
      '''),
      parameters: {'company': company, 'root': root},
    );
    return rows.map((row) => row.toColumnMap()).toList();
  }

  bool _sameIds(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  bool _parentKindAllows(String childKind, String parentKind) => switch (
    childKind,
  ) {
    'section' => parentKind == 'department',
    'team' => parentKind == 'department' || parentKind == 'section',
    'cost_center' =>
      parentKind == 'department' ||
          parentKind == 'section' ||
          parentKind == 'team',
    _ => false,
  };

  Map<String, dynamic>? _canonicalFields(Map<String, dynamic>? fields) {
    if (fields == null) return null;
    final canonical = Map<String, dynamic>.from(fields)
      ..remove('_branch_id_provided')
      ..remove('_parent_id_provided');
    final rawVersions = canonical.remove('subtree_versions');
    final isMove = fields.containsKey('source_branch_id') ||
        fields.containsKey('subtree_versions');
    if (isMove) {
      for (final key in ['source_branch_id', 'branch_id', 'parent_id']) {
        final value = canonical[key];
        if (value is String) canonical[key] = value.toLowerCase();
      }
    }
    if (rawVersions is Map<String, int>) {
      final entries = rawVersions.entries.toList()
        ..sort((left, right) => left.key.compareTo(right.key));
      final pairs = entries.map((entry) => [entry.key.toLowerCase(), entry.value]);
      canonical['subtree_versions_sha256'] = sha256
          .convert(utf8.encode(jsonEncode(pairs.toList())))
          .toString();
    }
    return canonical;
  }

  Future<void> _lockTree(Session tx, String company) async {
    await tx.execute(
      Sql.named('''
        SELECT pg_advisory_xact_lock(
          hashtextextended(
            CAST(CAST(@company AS uuid) AS text) || ':organization_tree',0))
      '''),
      parameters: {'company': company},
    );
  }

  Future<void> _lockActiveBranches(
    Session tx,
    String company,
    List<String?> values,
  ) async {
    final branches = values.whereType<String>().toSet().toList()..sort();
    if (branches.isEmpty) return;
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,archived_at IS NULL
        FROM hr.branch
        WHERE company_id=CAST(@company AS uuid)
          AND id=ANY(CAST(@branches AS uuid[]))
        ORDER BY id
        FOR SHARE
      '''),
      parameters: {'company': company, 'branches': branches},
    );
    if (rows.length != branches.length || rows.any((row) => row[1] != true)) {
      throw const OperationConflict();
    }
  }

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
