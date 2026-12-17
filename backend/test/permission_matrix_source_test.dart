import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, greaterThanOrEqualTo(0), reason: 'missing source marker: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source marker: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final companyRoles = File('lib/src/data/company_roles.dart').readAsStringSync();
  final branchRoles = File('lib/src/data/branch_roles.dart').readAsStringSync();
  final branchRequest = File(
    'lib/src/infrastructure/branch_role_request.dart',
  ).readAsStringSync();
  final companyAccess = File(
    '../desktop/lib/presentation/company_access.dart',
  ).readAsStringSync();

  group('F07 permission matrix source guards', () {
    test('company role reads and changes require company-scoped access', () {
      for (final section in [
        _section(companyRoles, 'Future<({List<Map<String, dynamic>> items, bool canManage})> roles(', 'Future<({List<Map<String, dynamic>> items, bool canManage})> members('),
        _section(companyRoles, 'Future<({List<Map<String, dynamic>> items, bool canManage})> members(', 'Future<Map<String, dynamic>> replaceMemberRoles('),
      ]) {
        expect(section, contains('_actor(tx, actor)'));
        expect(section, contains("'company.read'"));
        expect(section, contains("'company.manage'"));
        expect(section, contains('canManage: access.single[1] == true'));
      }

      final replace = _section(
        companyRoles,
        'Future<Map<String, dynamic>> replaceMemberRoles(',
        'bool _sameRoles(',
      );
      expect(replace, contains("permission: 'company.manage'"));
      expect(replace, contains('AuthorizationGate('));
      expect(replace, contains('actorIds: [actor, member]'));
      expect(replace, contains('AuthorizationGateMode.exclusive'));
      expect(replace, contains('WHERE m.company_id=CAST(@company AS uuid) AND m.user_id=CAST(@member AS uuid)'));
      expect(replace, contains('if (currentVersion != version)'));
      expect(replace, contains("currentRoles.contains('administrator')"));
      expect(replace, contains('FinalCompanyAdministratorConflict'));
      expect(replace, contains('final actorPermissionRows'));
      expect(replace, contains('FROM hr.permission_grant'));
      expect(replace, contains('final actorPermissions'));
      expect(replace, contains('final currentTargetPermissionRows'));
      expect(replace, contains('final currentTargetPermissions'));
      expect(replace, contains('final nextTargetPermissions'));
      expect(replace, contains('UNION'));
      final currentPermissionQuery = replace.substring(
        replace.indexOf('final currentTargetPermissionRows'),
        replace.indexOf('final currentTargetPermissions'),
      );
      expect(currentPermissionQuery, contains('FROM hr.user_company_role'));
      expect(currentPermissionQuery, contains('JOIN hr.role_permission'));
      expect(currentPermissionQuery, isNot(contains('permission_grant')));
      final nextPermissionQuery = replace.substring(
        replace.indexOf('final nextTargetPermissionRows'),
        replace.indexOf('final nextTargetPermissions'),
      );
      expect(nextPermissionQuery, contains('FROM hr.role_permission'));
      expect(nextPermissionQuery, contains('role_code=ANY(CAST(@roles AS text[]))'));
      expect(nextPermissionQuery, isNot(contains('permission_grant')));
      expect(replace, contains('final addedPermissions'));
      expect(replace, contains('final removedPermissions'));
      expect(replace, contains('!actorPermissions.contains(permission)'));
      expect(replace, contains('throw const OperationDenied()'));
      expect(replace, contains('_audit('));
    });

    test('branch role reads and writes are company and active-branch scoped', () {
      final assignments = _section(
        branchRoles,
        'Future<({List<Map<String, dynamic>> assignments, List<Map<String, dynamic>> roles})>\n  assignments(',
        'Future<Map<String, dynamic>> replaceMemberRoles(',
      );
      expect(assignments, contains("'company.manage'"));
      final assignmentGlobalGate = assignments.indexOf("'company.manage'");
      final assignmentActiveBranch = assignments.indexOf(
        'b.id=CAST(@branch AS uuid) AND b.archived_at IS NULL',
      );
      final assignmentBranchCapability = assignments.indexOf(
        'hr.can_access_branch(',
      );
      expect(assignmentGlobalGate, greaterThanOrEqualTo(0));
      expect(assignmentActiveBranch, greaterThan(assignmentGlobalGate));
      expect(assignmentBranchCapability, greaterThan(assignmentActiveBranch));
      expect(assignments, contains('if (access.single[0] != true)'));
      expect(assignments, contains('if (access.single[1] != true)'));
      expect(assignments, contains('if (access.single[2] != true)'));
      expect(assignments, contains('b.company_id=CAST(@company AS uuid)'));
      expect(assignments, contains('b.id=CAST(@branch AS uuid) AND b.archived_at IS NULL'));
      expect(assignments, contains('WHERE m.company_id=CAST(@company AS uuid)'));
      expect(assignments, contains('branch_id=CAST(@branch AS uuid)'));

      final replace = _section(
        branchRoles,
        'Future<Map<String, dynamic>> replaceMemberRoles(',
        'bool _sameRoles(',
      );
      expect(replace, contains("permission: 'company.manage'"));
      expect(replace, contains('AuthorizationGate('));
      expect(replace, contains('actorIds: [actor, member]'));
      expect(replace, contains('scopeBranches: [branch]'));
      expect(replace, contains("scopePermissions: ['company.manage']"));
      expect(replace, contains('withinTransaction: tx'));
      final companyAccess = replace.indexOf('SELECT hr.can_access(');
      final activeBranchLock = replace.indexOf(
        'SELECT archived_at IS NULL FROM hr.branch',
      );
      final receiptApply = replace.indexOf('return operations.apply(');
      expect(companyAccess, greaterThanOrEqualTo(0));
      expect(activeBranchLock, greaterThan(companyAccess));
      expect(receiptApply, greaterThan(activeBranchLock));
      expect(replace, contains('branch_id=CAST(@branch AS uuid)'));
      expect(replace, contains('SELECT archived_at IS NULL FROM hr.branch'));
      expect(replace, contains('m.company_id=CAST(@company AS uuid)'));
      expect(replace, contains('currentVersion != version'));
      expect(replace, contains("role_code<>'organization_link_corrector'"));
      expect(replace, contains('final changedPermissions'));
      expect(replace, contains('currentPermissions.difference(nextPermissions)'));
      expect(replace, contains('nextPermissions.difference(currentPermissions)'));
      expect(replace, contains('final currentPermissionRows'));
      expect(replace, contains('FROM hr.user_branch_role assigned'));
      expect(replace, contains('final nextPermissionRows'));
      expect(replace, contains('role_code=ANY(CAST(@roles AS text[]))'));
      expect(replace, contains('hr.can_access_branch('));
      expect(replace, contains('throw const OperationDenied()'));
    });

    test('branch role HTTP boundary validates route, method, and role list', () {
      expect(
        branchRequest,
        contains(r"'/v1/companies/($directoryUuid)/branches/($directoryUuid)/role-assignments'"),
      );
      expect(
        branchRequest,
        contains(r"'/v1/companies/($directoryUuid)/branches/($directoryUuid)/members/($directoryUuid)/roles'"),
      );
      expect(branchRequest, contains("request.method != 'GET'"));
      expect(branchRequest, contains("request.method != 'PUT'"));
      expect(branchRequest, contains('value.length > 64'));
      expect(branchRequest, contains('selected.contains(item)'));
      expect(branchRequest, contains('on OperationDenied'));
      expect(branchRequest, contains('on BranchRoleBranchNotFound'));
      expect(branchRequest, contains('403'));
      expect(branchRequest, contains('404'));
      expect(branchRequest, contains('409'));
    });

    test('UI rechecks server capabilities and keeps company and branch roles separate', () {
      expect(companyAccess, contains('_canManage = roleDirectory.canManage && memberDirectory.canManage'));
      expect(companyAccess, contains('if (!_canManage || member.disabled'));
      expect(companyAccess, contains('if (!_canManage ||\n        !_branchCanManage'));
      expect(companyAccess, contains('result.canManage'));
      expect(companyAccess, contains('!_canManage) return;'));
      expect(companyAccess, contains('!_branchCanManage'));
      expect(companyAccess, contains('_selectedBranchId != branchId'));
      expect(companyAccess, contains('currentMember.first.disabled'));
      expect(companyAccess, contains('currentMember.first.roleVersion != member.roleVersion'));
      expect(companyAccess, contains('currentMember.first.version != member.version'));
      expect(companyAccess, contains('do not change company roles above'));
      expect(companyAccess, contains('updateCompanyMemberRoles('));
      expect(companyAccess, contains('updateBranchMemberRoles('));
      expect(companyAccess, contains('ApiFailure.forbidden'));
    });
  });
}
