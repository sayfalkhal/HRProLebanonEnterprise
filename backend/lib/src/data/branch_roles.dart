import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class BranchRoleBranchNotFound implements Exception {
  const BranchRoleBranchNotFound();
}

final class BranchRoleMemberNotFound implements Exception {
  const BranchRoleMemberNotFound();
}

final class BranchRoleCodeInvalid implements Exception {
  const BranchRoleCodeInvalid();
}

final class BranchRoles {
  BranchRoles(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<({List<Map<String, dynamic>> assignments, List<Map<String, dynamic>> roles})>
  assignments({
    required String actor,
    required String company,
    required String branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'company.manage'),
          EXISTS (SELECT 1 FROM hr.branch b
            WHERE b.company_id=CAST(@company AS uuid)
              AND b.id=CAST(@branch AS uuid) AND b.archived_at IS NULL),
          hr.can_access_branch(
            CAST(@company AS uuid),CAST(@branch AS uuid),'company.manage')
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (access.single[0] != true) throw const OperationDenied();
    if (access.single[1] != true) throw const BranchRoleBranchNotFound();
    if (access.single[2] != true) throw const OperationDenied();

    final members = await tx.execute(
      Sql.named('''
        SELECT m.user_id::text,u.username,u.disabled_at IS NOT NULL AS disabled,
          COALESCE(v.version,1) AS version,
          COALESCE(array_agg(ubr.role_code ORDER BY ubr.role_code)
            FILTER (WHERE ubr.role_code IS NOT NULL),ARRAY[]::text[]) AS roles
        FROM hr.membership m
        JOIN hr.app_user u ON u.id=m.user_id
        LEFT JOIN hr.user_branch_role_version v
          ON v.company_id=m.company_id AND v.branch_id=CAST(@branch AS uuid)
          AND v.user_id=m.user_id
        LEFT JOIN hr.user_branch_role ubr
          ON ubr.company_id=m.company_id AND ubr.branch_id=CAST(@branch AS uuid)
          AND ubr.user_id=m.user_id
          AND ubr.role_code<>'organization_link_corrector'
          AND NOT EXISTS (
            SELECT 1 FROM hr.role_permission correction_permission
            WHERE correction_permission.company_id=ubr.company_id
              AND correction_permission.role_code=ubr.role_code
              AND correction_permission.permission='employee.organization_link.correct'
          )
        WHERE m.company_id=CAST(@company AS uuid)
        GROUP BY m.company_id,m.user_id,u.username,u.disabled_at,v.version
        ORDER BY u.username,m.user_id
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    final roleRows = await tx.execute(
      Sql.named('''
        SELECT r.role_code,r.title,
          COALESCE(array_agg(p.permission ORDER BY p.permission)
            FILTER (WHERE p.permission IS NOT NULL),ARRAY[]::text[]) AS permissions
        FROM hr.company_role r
        LEFT JOIN hr.role_permission p
          ON p.company_id=r.company_id AND p.role_code=r.role_code
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.role_code<>'organization_link_corrector'
          AND NOT EXISTS (
            SELECT 1 FROM hr.role_permission correction_permission
            WHERE correction_permission.company_id=r.company_id
              AND correction_permission.role_code=r.role_code
              AND correction_permission.permission='employee.organization_link.correct'
          )
        GROUP BY r.company_id,r.role_code,r.title
        ORDER BY r.role_code
      '''),
      parameters: {'company': company},
    );
    return (
      assignments: members.map((row) => row.toColumnMap()).toList(),
      roles: roleRows.map((row) => row.toColumnMap()).toList(),
    );
  });

  Future<Map<String, dynamic>> replaceMemberRoles({
    required String actor,
    required String company,
    required String branch,
    required String member,
    required String operation,
    required int version,
    required List<String> roles,
  }) async {
    final gate = AuthorizationGate(
      company: company,
      actorIds: [actor, member],
      mode: AuthorizationGateMode.exclusive,
    );
    return pool.runTx((tx) async {
      await _actor(tx, actor);
      await IdempotentOperations.acquireAuthorizationGate(tx, gate);
      final access = await tx.execute(
        Sql.named('''
          SELECT hr.can_access(CAST(@company AS uuid),'company.manage')
        '''),
        parameters: {'company': company},
      );
      if (access.single[0] != true) throw const OperationDenied();
      final branchAccess = await tx.execute(
        Sql.named('''
          SELECT archived_at IS NULL FROM hr.branch
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'branch': branch},
      );
      if (branchAccess.isEmpty || branchAccess.single[0] != true) {
        throw const BranchRoleBranchNotFound();
      }
      return operations.apply(
        actor: actor,
        company: company,
        operation: operation,
        permission: 'company.manage',
        scopeBranches: [branch],
        scopePermissions: ['company.manage'],
        canonicalInput: jsonEncode([
          'replace_branch_member_roles',
          branch,
          member,
          version,
          roles,
        ]),
        authorizationGate: gate,
        withinTransaction: tx,
        mutate: (tx) async {
          final branchRow = await tx.execute(
            Sql.named('''
              SELECT archived_at IS NULL FROM hr.branch
              WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)
              FOR UPDATE
            '''),
            parameters: {'company': company, 'branch': branch},
          );
          if (branchRow.isEmpty || branchRow.single[0] != true) {
            throw const BranchRoleBranchNotFound();
          }
          await tx.execute(
            Sql.named('''
              SELECT pg_advisory_xact_lock(hashtextextended(
                @company || ':' || @branch || ':' || @member || ':branch_roles',0))
            '''),
            parameters: {'company': company, 'branch': branch, 'member': member},
          );
          final membership = await tx.execute(
            Sql.named('''
              SELECT 1 FROM hr.membership m
              JOIN hr.app_user u ON u.id=m.user_id AND u.disabled_at IS NULL
              WHERE m.company_id=CAST(@company AS uuid) AND m.user_id=CAST(@member AS uuid)
              FOR UPDATE
            '''),
            parameters: {'company': company, 'member': member},
          );
          if (membership.isEmpty) throw const BranchRoleMemberNotFound();

          final versionRows = await tx.execute(
            Sql.named('''
              SELECT version FROM hr.user_branch_role_version
              WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                AND user_id=CAST(@member AS uuid)
              FOR UPDATE
            '''),
            parameters: {'company': company, 'branch': branch, 'member': member},
          );
          final currentVersion = versionRows.isEmpty
              ? 1
              : versionRows.single[0] as int;
          if (currentVersion != version) throw const OperationConflict();

          final availableRows = await tx.execute(
            Sql.named('''
              SELECT role.role_code FROM hr.company_role role
              WHERE role.company_id=CAST(@company AS uuid)
                AND role.role_code<>'organization_link_corrector'
                AND NOT EXISTS (
                  SELECT 1 FROM hr.role_permission correction_permission
                  WHERE correction_permission.company_id=role.company_id
                    AND correction_permission.role_code=role.role_code
                    AND correction_permission.permission='employee.organization_link.correct'
                )
            '''),
            parameters: {'company': company},
          );
          final available = availableRows.map((row) => row[0] as String).toSet();
          if (roles.any((role) => !available.contains(role))) {
            throw const BranchRoleCodeInvalid();
          }
          final currentRows = await tx.execute(
            Sql.named('''
              SELECT role_code FROM hr.user_branch_role
              WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                AND user_id=CAST(@member AS uuid)
              ORDER BY role_code
            '''),
            parameters: {'company': company, 'branch': branch, 'member': member},
          );
          final currentRoles = currentRows.map((row) => row[0] as String).toList();
          if (_sameRoles(currentRoles, roles)) {
            return {
              'branch_id': branch,
              'user_id': member,
              'roles': currentRoles,
              'version': currentVersion,
            };
          }

          final currentPermissionRows = await tx.execute(
            Sql.named('''
              SELECT DISTINCT rp.permission
              FROM hr.user_branch_role assigned
              JOIN hr.role_permission rp
                ON rp.company_id=assigned.company_id AND rp.role_code=assigned.role_code
              WHERE assigned.company_id=CAST(@company AS uuid)
                AND assigned.branch_id=CAST(@branch AS uuid)
                AND assigned.user_id=CAST(@member AS uuid)
            '''),
            parameters: {'company': company, 'branch': branch, 'member': member},
          );
          final currentPermissions = currentPermissionRows
              .map((row) => row[0] as String)
              .toSet();
          final nextPermissionRows = await tx.execute(
            Sql.named('''
              SELECT DISTINCT permission FROM hr.role_permission
              WHERE company_id=CAST(@company AS uuid)
                AND role_code=ANY(CAST(@roles AS text[]))
            '''),
            parameters: {'company': company, 'roles': roles},
          );
          final nextPermissions = nextPermissionRows
              .map((row) => row[0] as String)
              .toSet();
          final changedPermissions = {
            ...currentPermissions.difference(nextPermissions),
            ...nextPermissions.difference(currentPermissions),
          };
          if (changedPermissions.isNotEmpty) {
            final unauthorized = await tx.execute(
              Sql.named('''
                SELECT EXISTS (
                  SELECT 1 FROM unnest(CAST(@permissions AS text[])) AS changed(permission)
                  WHERE NOT hr.can_delegate_branch(
                    CAST(@company AS uuid),CAST(@branch AS uuid),
                    CAST(@actor AS uuid),changed.permission)
                )
              '''),
              parameters: {
                'company': company,
                'branch': branch,
                'actor': actor,
                'permissions': changedPermissions.toList(),
              },
            );
            if (unauthorized.single[0] == true) throw const OperationDenied();
          }

          final administratorChanged =
              currentRoles.contains('administrator') !=
              roles.contains('administrator');
          await tx.execute(
            Sql.named('''
              SELECT pg_advisory_xact_lock(hashtextextended(
                CAST(@company AS text) || ':role_approval_policy',0))
            '''),
            parameters: {'company': company},
          );
          final approvalRows = await tx.execute(
            Sql.named('''
              SELECT DISTINCT ON (permission) permission,approval_levels
              FROM hr.role_approval_policy
              WHERE company_id=CAST(@company AS uuid)
                AND permission=ANY(CAST(@permissions AS text[]))
                AND (branch_id=CAST(@branch AS uuid) OR branch_id IS NULL)
              ORDER BY permission,(branch_id IS NOT NULL) DESC
            '''),
            parameters: {
              'company': company,
              'branch': branch,
              'permissions': changedPermissions.toList(),
            },
          );
          if (administratorChanged || approvalRows.isNotEmpty) {
            var approvalLevels = administratorChanged ? 2 : 0;
            for (final row in approvalRows) {
              final levels = row[1] as int;
              if (levels > approvalLevels) approvalLevels = levels;
            }
            final requestRows = await tx.execute(
              Sql.named('''
                INSERT INTO hr.role_change_request(
                  company_id,branch_id,member_id,requested_by,requested_roles,
                  expected_version,approval_levels,current_level,status,operation_id)
                VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),
                  CAST(@member AS uuid),CAST(@actor AS uuid),CAST(@roles AS text[]),
                  @expected,@levels,1,'pending_approval',CAST(@operation AS uuid))
                RETURNING id::text,approval_levels,current_level,version
              '''),
              parameters: {
                'company': company,
                'branch': branch,
                'member': member,
                'actor': actor,
                'roles': roles,
                'expected': currentVersion,
                'levels': approvalLevels,
                'operation': operation,
              },
            );
            final request = requestRows.single;
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
                VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
                  'branch.member.roles_change_requested',CAST(@member AS uuid),
                  CAST(@details AS jsonb))
              '''),
              parameters: {
                'company': company,
                'actor': actor,
                'member': member,
                'details': jsonEncode({
                  'branch_id': branch,
                  'request_id': request[0],
                  'previous_roles': currentRoles,
                  'requested_roles': roles,
                  'approval_levels': request[1],
                }),
              },
            );
            return {
              'status': 'pending_approval',
              'request_id': request[0],
              'approval_levels': request[1],
              'current_level': request[2],
              'version': request[3],
            };
          }

          final nextVersion = currentVersion + 1;
          if (versionRows.isEmpty) {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.user_branch_role_version(
                  company_id,branch_id,user_id,version)
                VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),
                  CAST(@member AS uuid),@version)
              '''),
              parameters: {
                'company': company,
                'branch': branch,
                'member': member,
                'version': nextVersion,
              },
            );
          } else {
            await tx.execute(
              Sql.named('''
                UPDATE hr.user_branch_role_version SET version=@next,updated_at=now()
                WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                  AND user_id=CAST(@member AS uuid) AND version=@current
              '''),
              parameters: {
                'company': company,
                'branch': branch,
                'member': member,
                'current': currentVersion,
                'next': nextVersion,
              },
            );
          }
          await tx.execute(
            Sql.named('''
              DELETE FROM hr.user_branch_role
              WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                AND user_id=CAST(@member AS uuid)
            '''),
            parameters: {'company': company, 'branch': branch, 'member': member},
          );
          for (final role in roles) {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.user_branch_role(
                  company_id,branch_id,user_id,role_code,created_by)
                VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),
                  CAST(@member AS uuid),@role,CAST(@actor AS uuid))
              '''),
              parameters: {
                'company': company,
                'branch': branch,
                'member': member,
                'role': role,
                'actor': actor,
              },
            );
          }
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
              VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
                'branch.member.roles_changed',CAST(@member AS uuid),CAST(@details AS jsonb))
            '''),
            parameters: {
              'company': company,
              'actor': actor,
              'member': member,
              'details': jsonEncode({
                'branch_id': branch,
                'previous_roles': currentRoles,
                'new_roles': roles,
                'version': nextVersion,
              }),
            },
          );
          return {
            'branch_id': branch,
            'user_id': member,
            'roles': roles,
            'version': nextVersion,
          };
        },
      );
    });
  }

  bool _sameRoles(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }
}
