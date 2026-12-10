import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class CompanyRoleMemberNotFound implements Exception {
  const CompanyRoleMemberNotFound();
}

final class CompanyRoleCodeInvalid implements Exception {
  const CompanyRoleCodeInvalid();
}

final class FinalCompanyAdministratorConflict implements Exception {
  const FinalCompanyAdministratorConflict();
}

final class RoleDelegationNotFound implements Exception {
  const RoleDelegationNotFound();
}

final class RoleChangeRequestNotFound implements Exception {
  const RoleChangeRequestNotFound();
}

final class CompanyRoles {
  static final _permissionCode = RegExp(r'^[a-z][a-z_.]{2,79}$');

  CompanyRoles(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<({List<Map<String, dynamic>> items, bool canManage})> roles(
    String actor,
    String company,
  ) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'company.read')
          OR hr.can_access(CAST(@company AS uuid),'company.manage'),
          hr.can_access(CAST(@company AS uuid),'company.manage')
      '''),
      parameters: {'company': company},
    );
    if (access.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.role_code,r.title,
          COALESCE(array_agg(p.permission ORDER BY p.permission)
            FILTER (WHERE p.permission IS NOT NULL),ARRAY[]::text[]) AS permissions
        FROM hr.company_role r
        LEFT JOIN hr.role_permission p
          ON p.company_id=r.company_id AND p.role_code=r.role_code
        WHERE r.company_id=CAST(@company AS uuid)
        GROUP BY r.company_id,r.role_code,r.title
        ORDER BY r.role_code
      '''),
      parameters: {'company': company},
    );
    return (
      items: rows.map((row) => row.toColumnMap()).toList(),
      canManage: access.single[1] == true,
    );
  });

  Future<({List<Map<String, dynamic>> items, bool canManage})> members(
    String actor,
    String company,
  ) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'company.read')
          OR hr.can_access(CAST(@company AS uuid),'company.manage'),
          hr.can_access(CAST(@company AS uuid),'company.manage')
      '''),
      parameters: {'company': company},
    );
    if (access.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT m.user_id::text,u.username,u.disabled_at IS NOT NULL AS disabled,
          m.role_version,
          COALESCE(array_agg(r.role_code ORDER BY r.role_code)
            FILTER (WHERE r.role_code IS NOT NULL),ARRAY[]::text[]) AS roles
        FROM hr.membership m
        JOIN hr.app_user u ON u.id=m.user_id
        LEFT JOIN hr.user_company_role r
          ON r.company_id=m.company_id AND r.user_id=m.user_id
        WHERE m.company_id=CAST(@company AS uuid)
        GROUP BY m.company_id,m.user_id,u.username,u.disabled_at,m.role_version
        ORDER BY u.username
      '''),
      parameters: {'company': company},
    );
    return (
      items: rows.map((row) => row.toColumnMap()).toList(),
      canManage: access.single[1] == true,
    );
  });

  Future<Map<String, dynamic>> replaceMemberRoles({
    required String actor,
    required String company,
    required String member,
    required String operation,
    required int version,
    required List<String> roles,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'company.manage',
    canonicalInput: jsonEncode([
      'replace_member_roles',
      member,
      version,
      roles,
    ]),
    authorizationGate: AuthorizationGate(
      company: company,
      actorIds: [actor, member],
      mode: AuthorizationGateMode.exclusive,
    ),
    mutate: (tx) async {
      await tx.execute(
        Sql.named(
          "SELECT pg_advisory_xact_lock(hashtextextended(@company || ':roles',0))",
        ),
        parameters: {'company': company},
      );
      final membership = await tx.execute(
        Sql.named('''
          SELECT m.role_version,u.disabled_at IS NULL
          FROM hr.membership m JOIN hr.app_user u ON u.id=m.user_id
          WHERE m.company_id=CAST(@company AS uuid) AND m.user_id=CAST(@member AS uuid)
          FOR UPDATE OF m
        '''),
        parameters: {'company': company, 'member': member},
      );
      if (membership.isEmpty) throw const CompanyRoleMemberNotFound();
      final currentVersion = membership.single[0] as int;
      if (currentVersion != version) throw const OperationConflict();

      final availableRows = await tx.execute(
        Sql.named('''
          SELECT role_code FROM hr.company_role
          WHERE company_id=CAST(@company AS uuid)
        '''),
        parameters: {'company': company},
      );
      final available = availableRows.map((row) => row[0] as String).toSet();
      if (roles.any((role) => !available.contains(role))) {
        throw const CompanyRoleCodeInvalid();
      }

      final currentRows = await tx.execute(
        Sql.named('''
          SELECT role_code FROM hr.user_company_role
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@member AS uuid)
          ORDER BY role_code
        '''),
        parameters: {'company': company, 'member': member},
      );
      final currentRoles = currentRows.map((row) => row[0] as String).toList();
      if (_sameRoles(currentRoles, roles)) {
        return {
          'user_id': member,
          'roles': currentRoles,
          'role_version': currentVersion,
        };
      }

      final actorPermissionRows = await tx.execute(
        Sql.named('''
          SELECT permission FROM hr.permission_grant
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
          UNION
          SELECT rp.permission
          FROM hr.user_company_role assigned
          JOIN hr.role_permission rp
            ON rp.company_id=assigned.company_id AND rp.role_code=assigned.role_code
          WHERE assigned.company_id=CAST(@company AS uuid)
            AND assigned.user_id=CAST(@actor AS uuid)
        '''),
        parameters: {'company': company, 'actor': actor},
      );
      final actorPermissions = actorPermissionRows
          .map((row) => row[0] as String)
          .toSet();
      final currentTargetPermissionRows = await tx.execute(
        Sql.named('''
          SELECT DISTINCT rp.permission
          FROM hr.user_company_role assigned
          JOIN hr.role_permission rp
            ON rp.company_id=assigned.company_id AND rp.role_code=assigned.role_code
          WHERE assigned.company_id=CAST(@company AS uuid)
            AND assigned.user_id=CAST(@member AS uuid)
        '''),
        parameters: {'company': company, 'member': member},
      );
      final currentTargetPermissions = currentTargetPermissionRows
          .map((row) => row[0] as String)
          .toSet();
      final nextTargetPermissionRows = await tx.execute(
        Sql.named('''
          SELECT DISTINCT permission FROM hr.role_permission
          WHERE company_id=CAST(@company AS uuid)
            AND role_code=ANY(CAST(@roles AS text[]))
        '''),
        parameters: {'company': company, 'roles': roles},
      );
      final nextTargetPermissions = nextTargetPermissionRows
          .map((row) => row[0] as String)
          .toSet();
      final addedPermissions =
          nextTargetPermissions.difference(currentTargetPermissions);
      final removedPermissions =
          currentTargetPermissions.difference(nextTargetPermissions);
      if (addedPermissions.any(
            (permission) => !actorPermissions.contains(permission),
          ) ||
          removedPermissions.any(
            (permission) => !actorPermissions.contains(permission),
          )) {
        throw const OperationDenied();
      }

      final changedPermissions = {
        ...addedPermissions,
        ...removedPermissions,
      };
      final policy = await tx.execute(
        Sql.named('''
          SELECT max(approval_levels)
          FROM hr.role_approval_policy
          WHERE company_id=CAST(@company AS uuid) AND branch_id IS NULL
            AND permission=ANY(CAST(@permissions AS text[]))
        '''),
        parameters: {
          'company': company,
          'permissions': changedPermissions.toList(),
        },
      );
      final administratorChanged =
          currentRoles.contains('administrator') !=
          roles.contains('administrator');
      final configuredLevels = policy.single[0] as int? ?? 0;
      final approvalLevels = administratorChanged
          ? (configuredLevels > 2 ? configuredLevels : 2)
          : configuredLevels;
      if (approvalLevels > 0) {
        final request = await tx.execute(
          Sql.named('''
            INSERT INTO hr.role_change_request(company_id,branch_id,member_id,
              requested_by,requested_roles,expected_version,approval_levels,
              current_level,status,operation_id)
            VALUES(CAST(@company AS uuid),NULL,CAST(@member AS uuid),
              CAST(@actor AS uuid),CAST(@roles AS text[]),@version,@levels,1,
              'pending_approval',CAST(@operation AS uuid))
            RETURNING id::text,branch_id::text,member_id::text,requested_by::text,
              requested_roles,expected_version,approval_levels,current_level,status,
              created_at::text,completed_at::text,version
          '''),
          parameters: {
            'company': company,
            'member': member,
            'actor': actor,
            'roles': roles,
            'version': currentVersion,
            'levels': approvalLevels,
            'operation': operation,
          },
        );
        await _auditWorkflow(
          tx,
          actor,
          company,
          request.single[0] as String,
          'role_change_requested',
          {'member_id': member, 'requested_roles': roles,
            'approval_levels': approvalLevels},
        );
        return {
          'status': 'pending_approval',
          'request_id': request.single[0],
          'approval_levels': approvalLevels,
          'current_level': 1,
          'version': request.single[11],
        };
      }

      if (currentRoles.contains('administrator') &&
          !roles.contains('administrator')) {
        final administrators = await tx.execute(
          Sql.named('''
            SELECT count(*),count(*) FILTER (WHERE u.disabled_at IS NULL)
            FROM hr.user_company_role r
            JOIN hr.app_user u ON u.id=r.user_id
            WHERE r.company_id=CAST(@company AS uuid)
              AND r.role_code='administrator'
          '''),
          parameters: {'company': company},
        );
        final counts = administrators.single;
        final targetIsActive = membership.single[1] == true;
        if ((counts[0] as int) <= 1 ||
            (targetIsActive && (counts[1] as int) <= 1) ||
            (!targetIsActive && (counts[1] as int) == 0)) {
          throw const FinalCompanyAdministratorConflict();
        }
      }

      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.membership SET role_version=role_version+1
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@member AS uuid)
            AND role_version=@version
          RETURNING role_version
        '''),
        parameters: {
          'company': company,
          'member': member,
          'version': version,
        },
      );
      if (updated.isEmpty) throw const OperationConflict();
      await tx.execute(
        Sql.named('''
          DELETE FROM hr.user_company_role
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@member AS uuid)
        '''),
        parameters: {'company': company, 'member': member},
      );
      for (final role in roles) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.user_company_role(company_id,user_id,role_code)
            VALUES(CAST(@company AS uuid),CAST(@member AS uuid),@role)
          '''),
          parameters: {'company': company, 'member': member, 'role': role},
        );
      }
      await _audit(
        tx,
        actor,
        company,
        member,
        currentRoles,
        roles,
        updated.single[0] as int,
      );
      return {
        'user_id': member,
        'roles': roles,
        'role_version': updated.single[0],
      };
    },
  );

  Future<Map<String, dynamic>> roleApprovalPolicies({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireDirectManage(tx, company, branch);
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text,permission,approval_levels,version
        FROM hr.role_approval_policy
        WHERE company_id=CAST(@company AS uuid)
          AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
        ORDER BY permission
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    return {
      'policies': [for (final row in rows) _policy(row)],
      'can_manage': true,
    };
  });

  Future<Map<String, dynamic>> setRoleApprovalPolicy({
    required String actor,
    required String company,
    required String permission,
    required int approvalLevels,
    required int version,
    required String operation,
    String? branch,
  }) {
    if (approvalLevels < 2 || approvalLevels > 8 || version < 0 ||
        !_permissionCode.hasMatch(permission)) {
      throw const FormatException('Invalid role approval policy');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'company.manage',
      scopeBranches: branch == null ? null : [branch],
      scopePermissions: const ['company.manage'],
      requireActiveBranches: branch != null,
      canonicalInput: jsonEncode([
        'role_approval_policy.set',branch,permission,approvalLevels,version,
      ]),
      authorizationGate: AuthorizationGate(
        company: company,
        actorIds: [actor],
        mode: AuthorizationGateMode.exclusive,
      ),
      mutate: (tx) async {
        await _requireDirectManage(tx, company, branch);
        await tx.execute(
          Sql.named('''SELECT pg_advisory_xact_lock(hashtextextended(
            CAST(@company AS text) || ':role_approval_policy',0))'''),
          parameters: {'company': company},
        );
        final current = await tx.execute(
          Sql.named('''
            SELECT version FROM hr.role_approval_policy
            WHERE company_id=CAST(@company AS uuid)
              AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
              AND permission=@permission FOR UPDATE
          '''),
          parameters: {
            'company': company,'branch': branch,'permission': permission,
          },
        );
        if (current.isEmpty) {
          if (version != 0) throw const OperationConflict();
          final inserted = await tx.execute(
            Sql.named('''
              INSERT INTO hr.role_approval_policy(company_id,branch_id,
                permission,approval_levels,version,updated_by)
              VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),@permission,
                @levels,1,CAST(@actor AS uuid))
              RETURNING branch_id::text,permission,approval_levels,version
            '''),
            parameters: {
              'company': company,'branch': branch,'permission': permission,
              'levels': approvalLevels,'actor': actor,
            },
          );
          await _auditWorkflow(
            tx, actor, company, permission, 'role_approval_policy.created',
            {'branch_id': branch, 'approval_levels': approvalLevels},
          );
          return {'policy': _policy(inserted.single)};
        }
        if (current.single[0] != version) throw const OperationConflict();
        final updated = await tx.execute(
          Sql.named('''
            UPDATE hr.role_approval_policy SET approval_levels=@levels,
              version=version+1,updated_by=CAST(@actor AS uuid),updated_at=now()
            WHERE company_id=CAST(@company AS uuid)
              AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
              AND permission=@permission AND version=@version
            RETURNING branch_id::text,permission,approval_levels,version
          '''),
          parameters: {
            'company': company,'branch': branch,'permission': permission,
            'levels': approvalLevels,'actor': actor,'version': version,
          },
        );
        if (updated.isEmpty) throw const OperationConflict();
        await _auditWorkflow(
          tx, actor, company, permission, 'role_approval_policy.updated',
          {'branch_id': branch, 'approval_levels': approvalLevels,
            'version': updated.single[3]},
        );
        return {'policy': _policy(updated.single)};
      },
    );
  }

  Future<Map<String, dynamic>> roleDelegations({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireManage(tx, company, branch);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,branch_id::text,delegator_id::text,delegate_id::text,
          permissions,starts_at::text,ends_at::text,revoked_at::text
        FROM hr.role_delegation
        WHERE company_id=CAST(@company AS uuid)
          AND (@branch IS NULL OR branch_id=CAST(@branch AS uuid))
        ORDER BY created_at DESC,id
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    return {'delegations': [for (final row in rows) _delegation(row)]};
  });

  Future<Map<String, dynamic>> createRoleDelegation({
    required String actor,
    required String company,
    required String branch,
    required String delegate,
    required List<String> permissions,
    required String startsAt,
    required String endsAt,
    required String operation,
  }) {
    final selected = [...permissions]..sort();
    final starts = DateTime.tryParse(startsAt)?.toUtc();
    final ends = DateTime.tryParse(endsAt)?.toUtc();
    if (delegate == actor || selected.isEmpty || selected.length > 64 ||
        selected.contains('company.manage') ||
        selected.toSet().length != selected.length ||
        selected.any((value) => !_permissionCode.hasMatch(value)) ||
        starts == null || ends == null || !starts.isBefore(ends)) {
      throw const FormatException('Invalid role delegation');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'company.manage',
      scopeBranches: [branch],
      scopePermissions: const ['company.manage'],
      requireActiveBranches: true,
      canonicalInput: jsonEncode([
        'role_delegation.create',branch,delegate,selected,
        starts.toIso8601String(),ends.toIso8601String(),
      ]),
      authorizationGate: AuthorizationGate(
        company: company,
        actorIds: [actor, delegate],
        mode: AuthorizationGateMode.exclusive,
      ),
      mutate: (tx) async {
        await _requireDirectManage(tx, company, branch);
        final unauthorized = await tx.execute(
          Sql.named('''
            SELECT EXISTS (
              SELECT 1 FROM unnest(CAST(@permissions AS text[])) requested(permission)
              WHERE NOT hr.can_delegate_branch(CAST(@company AS uuid),
                CAST(@branch AS uuid),CAST(@actor AS uuid),requested.permission)
            )
          '''),
          parameters: {
            'company': company,'actor': actor,'branch': branch,
            'permissions': selected,
          },
        );
        if (unauthorized.single[0] == true) {
          throw const OperationDenied();
        }
        final member = await tx.execute(
          Sql.named('''
            SELECT 1 FROM hr.membership m JOIN hr.app_user u ON u.id=m.user_id
            JOIN hr.branch b ON b.company_id=m.company_id
            WHERE m.company_id=CAST(@company AS uuid) AND m.user_id=CAST(@delegate AS uuid)
              AND u.disabled_at IS NULL AND b.id=CAST(@branch AS uuid)
              AND b.archived_at IS NULL FOR SHARE OF m,b
          '''),
          parameters: {'company': company,'delegate': delegate,'branch': branch},
        );
        if (member.isEmpty) throw const CompanyRoleMemberNotFound();
        final inserted = await tx.execute(
          Sql.named('''
            INSERT INTO hr.role_delegation(company_id,branch_id,delegator_id,
              delegate_id,permissions,starts_at,ends_at)
            VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@actor AS uuid),
              CAST(@delegate AS uuid),CAST(@permissions AS text[]),
              CAST(@starts AS timestamptz),CAST(@ends AS timestamptz))
            RETURNING id::text,branch_id::text,delegator_id::text,delegate_id::text,
              permissions,starts_at::text,ends_at::text,revoked_at::text
          '''),
          parameters: {
            'company': company,'branch': branch,'actor': actor,'delegate': delegate,
            'permissions': selected,'starts': starts.toIso8601String(),
            'ends': ends.toIso8601String(),
          },
        );
        await _auditWorkflow(
          tx, actor, company, inserted.single[0] as String,
          'role_delegation.created',
          {'branch_id': branch, 'delegate_id': delegate,'permissions': selected,
            'starts_at': starts.toIso8601String(),'ends_at': ends.toIso8601String()},
        );
        return {'delegation': _delegation(inserted.single)};
      },
    );
  }

  Future<Map<String, dynamic>> revokeRoleDelegation({
    required String actor,
    required String company,
    required String id,
    required String operation,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final scope = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.role_delegation
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
      '''),
      parameters: {'company': company, 'id': id},
    );
    if (scope.isEmpty) throw const RoleDelegationNotFound();
    final branch = scope.single[0] as String;
    await _requireManage(tx, company, branch);
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'company.manage',
      scopeBranches: [branch],
      scopePermissions: const ['company.manage'],
      requireActiveBranches: true,
      canonicalInput: jsonEncode(['role_delegation.revoke',id]),
      authorizationGate: AuthorizationGate(
        company: company,
        actorIds: [actor],
        mode: AuthorizationGateMode.exclusive,
      ),
      withinTransaction: tx,
      mutate: (tx) async {
        await _requireManage(tx, company, branch);
        final updated = await tx.execute(
          Sql.named('''
            UPDATE hr.role_delegation SET revoked_at=now()
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
              AND branch_id=CAST(@branch AS uuid) AND revoked_at IS NULL
            RETURNING id::text,branch_id::text,delegator_id::text,delegate_id::text,
              permissions,starts_at::text,ends_at::text,revoked_at::text
          '''),
          parameters: {'company': company,'id': id,'branch': branch},
        );
        if (updated.isEmpty) throw const RoleDelegationNotFound();
        await _auditWorkflow(
          tx, actor, company, id, 'role_delegation.revoked',
          {'branch_id': branch},
        );
        return {'delegation': _delegation(updated.single)};
      },
    );
  });

  Future<Map<String, dynamic>> roleChangeRequests({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireApprovalManage(tx, company, branch);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,branch_id::text,member_id::text,requested_by::text,
          requested_roles,expected_version,approval_levels,current_level,status,
          created_at::text,completed_at::text,version
        FROM hr.role_change_request
        WHERE company_id=CAST(@company AS uuid)
          AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
        ORDER BY created_at DESC,id
      '''),
      parameters: {'company': company,'branch': branch},
    );
    return {'requests': [for (final row in rows) _roleChangeRequest(row)]};
  });

  Future<Map<String, dynamic>> approveRoleChange({
    required String actor,
    required String company,
    required String requestId,
    required int version,
    required String operation,
    required bool approve,
    String? reason,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final requestScope = await tx.execute(
      Sql.named('''
        SELECT branch_id::text,member_id::text,requested_by::text
        FROM hr.role_change_request
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
      '''),
      parameters: {'company': company, 'id': requestId},
    );
    if (requestScope.isEmpty) throw const RoleChangeRequestNotFound();
    final branch = requestScope.single[0] as String?;
    final member = requestScope.single[1] as String;
    final requester = requestScope.single[2] as String;
    if (!approve && (reason == null || reason.trim().isEmpty || reason.length > 1000)) {
      throw const FormatException('A rejection reason is required');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'company.manage',
      scopeBranches: branch == null ? null : [branch],
      scopePermissions: const ['company.manage'],
      requireActiveBranches: branch != null,
      canonicalInput: jsonEncode([
        'role_change_request.decision',requestId,version,approve,reason,
      ]),
      authorizationGate: AuthorizationGate(
        company: company,
        actorIds: [actor, member, requester],
        mode: AuthorizationGateMode.exclusive,
      ),
      withinTransaction: tx,
      mutate: (tx) async {
        await _requireApprovalManage(tx, company, branch);
        final rows = await tx.execute(
          Sql.named('''
            SELECT requested_roles,expected_version,approval_levels,current_level,
              status,version,requested_by::text
            FROM hr.role_change_request
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            FOR UPDATE
          '''),
          parameters: {'company': company, 'id': requestId},
        );
        if (rows.isEmpty) throw const RoleChangeRequestNotFound();
        final row = rows.single;
        if (row[5] != version || row[4] != 'pending_approval') {
          throw const OperationConflict();
        }
        if (actor == (row[6] as String)) throw const OperationDenied();
        final previousDecision = await tx.execute(
          Sql.named('''
            SELECT 1 FROM hr.role_change_approval
            WHERE request_id=CAST(@id AS uuid) AND approver_id=CAST(@actor AS uuid)
          '''),
          parameters: {'id': requestId, 'actor': actor},
        );
        if (previousDecision.isNotEmpty) throw const OperationDenied();
        final roles = (row[0] as List<dynamic>).cast<String>();
        final delta = await _permissionDelta(
          tx, company, member, roles, branch: branch,
        );
        if (delta.isNotEmpty) {
          final denied = await tx.execute(
            Sql.named('''
              SELECT EXISTS (
                SELECT 1 FROM unnest(CAST(@permissions AS text[])) AS p(permission)
                WHERE CASE WHEN CAST(@branch AS uuid) IS NULL THEN
                  NOT hr.can_access(CAST(@company AS uuid),p.permission)
                ELSE NOT hr.can_delegate_branch(CAST(@company AS uuid),
                  CAST(@branch AS uuid),hr.actor_id(),p.permission)
                END
              )
            '''),
            parameters: {
              'company': company,'branch': branch,'permissions': delta,
            },
          );
          if (denied.single[0] == true) throw const OperationDenied();
        }
        final level = row[3] as int;
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.role_change_approval(request_id,level,approver_id,
              decision,decided_at,reason)
            VALUES(CAST(@id AS uuid),@level,CAST(@actor AS uuid),@decision,now(),@reason)
          '''),
          parameters: {
            'id': requestId,'level': level,'actor': actor,
            'decision': approve ? 'approved' : 'rejected','reason': reason,
          },
        );
        final completed = !approve || level == (row[2] as int);
        final nextLevel = approve && !completed ? level + 1 : level;
        final nextStatus = !approve
            ? 'rejected'
            : completed
                ? 'approved'
                : 'pending_approval';
        if (approve && completed) {
          await _applyApprovedRoleChange(
            tx,
            actor: actor,
            company: company,
            branch: branch,
            member: member,
            expectedVersion: row[1] as int,
            roles: roles,
          );
        }
        final updated = await tx.execute(
          Sql.named('''
            UPDATE hr.role_change_request SET current_level=@level,status=@status,
              version=version+1,completed_at=CASE WHEN @completed THEN now() ELSE NULL END
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
              AND version=@version
            RETURNING id::text,branch_id::text,member_id::text,requested_by::text,
              requested_roles,expected_version,approval_levels,current_level,status,
              created_at::text,completed_at::text,version
          '''),
          parameters: {
            'company': company,'id': requestId,'level': nextLevel,
            'status': nextStatus,'completed': completed,'version': version,
          },
        );
        if (updated.isEmpty) throw const OperationConflict();
        await _auditWorkflow(
          tx, actor, company, requestId,
          approve ? 'role_change_approval_recorded' : 'role_change_rejected',
          {'level': level,'status': nextStatus,'member_id': member,
            if (reason != null) 'reason': reason},
        );
        return _roleChangeRequest(updated.single);
      },
    );
  });

  Future<void> _requireManage(Session tx, String company, String? branch) async {
    final rows = await tx.execute(
      Sql.named(branch == null
          ? "SELECT hr.can_access(CAST(@company AS uuid),'company.manage')"
          : '''
              SELECT EXISTS (SELECT 1 FROM hr.branch b
                WHERE b.company_id=CAST(@company AS uuid)
                  AND b.id=CAST(@branch AS uuid) AND b.archived_at IS NULL)
                AND hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
                  'company.manage')
            '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<void> _requireDirectManage(
    Session tx,
    String company,
    String? branch,
  ) async {
    final rows = await tx.execute(
      Sql.named(branch == null
          ? "SELECT hr.can_access(CAST(@company AS uuid),'company.manage')"
          : '''
              SELECT EXISTS (SELECT 1 FROM hr.branch b
                WHERE b.company_id=CAST(@company AS uuid)
                  AND b.id=CAST(@branch AS uuid) AND b.archived_at IS NULL)
                AND hr.can_delegate_branch(CAST(@company AS uuid),
                  CAST(@branch AS uuid),hr.actor_id(),'company.manage')
            '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<void> _requireApprovalManage(
    Session tx,
    String company,
    String? branch,
  ) async {
    final rows = await tx.execute(
      Sql.named(branch == null
          ? "SELECT hr.can_access(CAST(@company AS uuid),'company.manage')"
          : '''
              SELECT EXISTS (SELECT 1 FROM hr.branch b
                WHERE b.company_id=CAST(@company AS uuid)
                  AND b.id=CAST(@branch AS uuid) AND b.archived_at IS NULL)
                AND hr.can_access(CAST(@company AS uuid),'company.manage')
                AND hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
                  'company.manage')
            '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Map<String, dynamic> _policy(dynamic row) => {
    'branch_id': row[0],
    'permission': row[1],
    'approval_levels': row[2],
    'version': row[3],
  };

  Map<String, dynamic> _delegation(dynamic row) => {
    'id': row[0],
    'branch_id': row[1],
    'delegator_id': row[2],
    'delegate_id': row[3],
    'permissions': (row[4] as List<dynamic>).cast<String>(),
    'starts_at': row[5],
    'ends_at': row[6],
    'revoked_at': row[7],
  };

  Map<String, dynamic> _roleChangeRequest(dynamic row) => {
    'id': row[0],
    'branch_id': row[1],
    'member_id': row[2],
    'requested_by': row[3],
    'requested_roles': (row[4] as List<dynamic>).cast<String>(),
    'expected_version': row[5],
    'approval_levels': row[6],
    'current_level': row[7],
    'status': row[8],
    'created_at': row[9],
    'completed_at': row[10],
    'version': row[11],
  };

  Future<List<String>> _permissionDelta(
    Session tx,
    String company,
    String member,
    List<String> roles, {
    String? branch,
  }) async {
    final current = await tx.execute(
      Sql.named(branch == null
          ? '''
              SELECT DISTINCT rp.permission FROM hr.user_company_role assigned
              JOIN hr.role_permission rp ON rp.company_id=assigned.company_id
                AND rp.role_code=assigned.role_code
              WHERE assigned.company_id=CAST(@company AS uuid)
                AND assigned.user_id=CAST(@member AS uuid)
            '''
          : '''
              SELECT DISTINCT rp.permission FROM hr.user_branch_role assigned
              JOIN hr.role_permission rp ON rp.company_id=assigned.company_id
                AND rp.role_code=assigned.role_code
              WHERE assigned.company_id=CAST(@company AS uuid)
                AND assigned.branch_id=CAST(@branch AS uuid)
                AND assigned.user_id=CAST(@member AS uuid)
            '''),
      parameters: {'company': company,'member': member,'branch': branch},
    );
    final next = await tx.execute(
      Sql.named('''
        SELECT DISTINCT permission FROM hr.role_permission
        WHERE company_id=CAST(@company AS uuid)
          AND role_code=ANY(CAST(@roles AS text[]))
      '''),
      parameters: {'company': company, 'roles': roles},
    );
    final currentPermissions = current.map((row) => row[0] as String).toSet();
    final nextPermissions = next.map((row) => row[0] as String).toSet();
    return {
      ...currentPermissions.difference(nextPermissions),
      ...nextPermissions.difference(currentPermissions),
    }.toList()..sort();
  }

  Future<void> _applyApprovedRoleChange(
    Session tx, {
    required String actor,
    required String company,
    required String? branch,
    required String member,
    required int expectedVersion,
    required List<String> roles,
  }) async {
    if (branch == null) {
      final memberRows = await tx.execute(
        Sql.named('''
          SELECT m.role_version,u.disabled_at IS NULL
          FROM hr.membership m JOIN hr.app_user u ON u.id=m.user_id
          WHERE m.company_id=CAST(@company AS uuid) AND m.user_id=CAST(@member AS uuid)
          FOR UPDATE OF m
        '''),
        parameters: {'company': company, 'member': member},
      );
      if (memberRows.isEmpty || memberRows.single[1] != true) {
        throw const CompanyRoleMemberNotFound();
      }
      final currentVersion = memberRows.single[0] as int;
      if (currentVersion != expectedVersion) throw const OperationConflict();
      final currentRows = await tx.execute(
        Sql.named('''
          SELECT role_code FROM hr.user_company_role
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@member AS uuid)
          ORDER BY role_code
        '''),
        parameters: {'company': company, 'member': member},
      );
      final currentRoles = currentRows.map((row) => row[0] as String).toList();
      final changed = await _permissionDelta(tx, company, member, roles);
      if (changed.isNotEmpty) {
        final direct = await tx.execute(
          Sql.named('''
            SELECT permission FROM hr.permission_grant
            WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
            UNION
            SELECT rp.permission FROM hr.user_company_role assigned
            JOIN hr.role_permission rp ON rp.company_id=assigned.company_id
              AND rp.role_code=assigned.role_code
            WHERE assigned.company_id=CAST(@company AS uuid)
              AND assigned.user_id=CAST(@actor AS uuid)
          '''),
          parameters: {'company': company, 'actor': actor},
        );
        final permissions = direct.map((row) => row[0] as String).toSet();
        if (changed.any((permission) => !permissions.contains(permission))) {
          throw const OperationDenied();
        }
      }
      if (currentRoles.contains('administrator') &&
          !roles.contains('administrator')) {
        final count = await tx.execute(
          Sql.named('''
            SELECT count(*),count(*) FILTER (WHERE u.disabled_at IS NULL)
            FROM hr.user_company_role r JOIN hr.app_user u ON u.id=r.user_id
            WHERE r.company_id=CAST(@company AS uuid) AND r.role_code='administrator'
          '''),
          parameters: {'company': company},
        );
        final total = count.single[0] as int;
        final active = count.single[1] as int;
        final targetActive = memberRows.single[1] == true;
        if (total <= 1 ||
            (targetActive && active <= 1) ||
            (!targetActive && active == 0)) {
          throw const FinalCompanyAdministratorConflict();
        }
      }
      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.membership SET role_version=role_version+1
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@member AS uuid)
            AND role_version=@version RETURNING role_version
        '''),
        parameters: {
          'company': company,'member': member,'version': expectedVersion,
        },
      );
      if (updated.isEmpty) throw const OperationConflict();
      await tx.execute(
        Sql.named('''
          DELETE FROM hr.user_company_role
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@member AS uuid)
        '''),
        parameters: {'company': company, 'member': member},
      );
      for (final role in roles) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.user_company_role(company_id,user_id,role_code)
            VALUES(CAST(@company AS uuid),CAST(@member AS uuid),@role)
          '''),
          parameters: {'company': company,'member': member,'role': role},
        );
      }
      await _audit(tx, actor, company, member, currentRoles, roles,
        updated.single[0] as int);
      return;
    }
    final branchRows = await tx.execute(
      Sql.named('''
        SELECT archived_at IS NULL FROM hr.branch
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (branchRows.isEmpty || branchRows.single[0] != true) {
      throw const OperationDenied();
    }
    final memberRows = await tx.execute(
      Sql.named('''
        SELECT 1 FROM hr.membership m JOIN hr.app_user u ON u.id=m.user_id
        WHERE m.company_id=CAST(@company AS uuid) AND m.user_id=CAST(@member AS uuid)
          AND u.disabled_at IS NULL FOR UPDATE OF m
      '''),
      parameters: {'company': company, 'member': member},
    );
    if (memberRows.isEmpty) throw const CompanyRoleMemberNotFound();
    await tx.execute(
      Sql.named('''SELECT pg_advisory_xact_lock(hashtextextended(
        @company || ':' || @branch || ':' || @member || ':branch_roles',0))'''),
      parameters: {'company': company, 'branch': branch, 'member': member},
    );
    final versions = await tx.execute(
      Sql.named('''
        SELECT version FROM hr.user_branch_role_version
        WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
          AND user_id=CAST(@member AS uuid) FOR UPDATE
      '''),
      parameters: {'company': company,'branch': branch,'member': member},
    );
    final currentVersion = versions.isEmpty ? 1 : versions.single[0] as int;
    if (currentVersion != expectedVersion) throw const OperationConflict();
    final currentRows = await tx.execute(
      Sql.named('''
        SELECT role_code FROM hr.user_branch_role
        WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
          AND user_id=CAST(@member AS uuid) ORDER BY role_code
      '''),
      parameters: {'company': company,'branch': branch,'member': member},
    );
    final currentRoles = currentRows.map((row) => row[0] as String).toList();
    final changed = await _permissionDelta(tx, company, member, roles, branch: branch);
    if (changed.isNotEmpty) {
      final denied = await tx.execute(
        Sql.named('''
          SELECT EXISTS (SELECT 1 FROM unnest(CAST(@permissions AS text[])) p(permission)
            WHERE NOT hr.can_delegate_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),hr.actor_id(),p.permission))
        '''),
        parameters: {'company': company,'branch': branch,'permissions': changed},
      );
      if (denied.single[0] == true) throw const OperationDenied();
    }
    final nextVersion = currentVersion + 1;
    if (versions.isEmpty) {
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.user_branch_role_version(company_id,branch_id,user_id,version)
          VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@member AS uuid),@version)
        '''),
        parameters: {'company': company,'branch': branch,'member': member,'version': nextVersion},
      );
    } else {
      await tx.execute(
        Sql.named('''
          UPDATE hr.user_branch_role_version SET version=@next,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
            AND user_id=CAST(@member AS uuid) AND version=@current
        '''),
        parameters: {
          'company': company,'branch': branch,'member': member,
          'current': currentVersion,'next': nextVersion,
        },
      );
    }
    await tx.execute(
      Sql.named('''
        DELETE FROM hr.user_branch_role
        WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
          AND user_id=CAST(@member AS uuid)
      '''),
      parameters: {'company': company,'branch': branch,'member': member},
    );
    for (final role in roles) {
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.user_branch_role(company_id,branch_id,user_id,role_code,created_by)
          VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@member AS uuid),
            @role,CAST(@actor AS uuid))
        '''),
        parameters: {'company': company,'branch': branch,'member': member,
          'role': role,'actor': actor},
      );
    }
    await _auditWorkflow(tx, actor, company, member, 'branch.member.roles_changed', {
      'branch_id': branch,'previous_roles': currentRoles,'new_roles': roles,
      'version': nextVersion,
    });
  }

  Future<void> _auditWorkflow(
    Session tx,
    String actor,
    String company,
    String resource,
    String action,
    Map<String, dynamic> details,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CASE WHEN @resource ~ '^[a-f0-9-]{36}$' THEN CAST(@resource AS uuid) ELSE NULL END,
          CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,'actor': actor,'action': action,
        'resource': resource,'details': jsonEncode(details),
      },
    );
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

  Future<void> _audit(
    Session tx,
    String actor,
    String company,
    String member,
    List<String> previous,
    List<String> current,
    int version,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),'company.member.roles_changed',
          CAST(@member AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'member': member,
        'details': jsonEncode({
          'previous_roles': previous,
          'new_roles': current,
          'role_version': version,
        }),
      },
    );
  }
}
