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

final class CompanyRoles {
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
