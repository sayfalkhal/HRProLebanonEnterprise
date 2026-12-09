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
  final roleRequest = File(
    'lib/src/infrastructure/company_role_request.dart',
  ).readAsStringSync();
  final migration = File(
    '../db/migrations/156_role_delegation_approval_workflow.sql',
  ).readAsStringSync();
  final hostClient = File('../desktop/lib/data/host_client.dart').readAsStringSync();
  final companyAccess = File(
    '../desktop/lib/presentation/company_access.dart',
  ).readAsStringSync();

  group('F07 role delegation and multi-level approval source guards', () {
    test('policy setup uses a versioned scoped write and bounded levels', () {
      expect(roleRequest, contains('role-approval-policies'));
      expect(roleRequest, contains('expectedVersion(request)'));
      expect(roleRequest, contains('operationId(request)'));
      expect(companyRoles, contains('approvalLevels < 2 || approvalLevels > 8'));
      expect(companyRoles, contains('version != 0'));
      expect(companyRoles, contains('version=version+1'));
      expect(companyRoles, contains("'role_approval_policy.created'"));
      expect(companyRoles, contains("'role_approval_policy.updated'"));
      expect(hostClient, contains(r"'/v1/companies/$company/role-approval-policies'"));
      expect(roleRequest, contains('role-approval-policies'));
      expect(companyAccess, contains('currentPolicy.isEmpty ? 0 : currentPolicy.first.version'));
      expect(companyAccess, contains('role-policy-save'));
    });

    test('delegation is branch scoped, temporary, revocable, and direct only', () {
      final delegateAccess = _section(
        migration,
        'CREATE FUNCTION hr.can_delegate_branch(',
        'REVOKE ALL ON FUNCTION hr.can_delegate_branch',
      );
      final branchAccess = _section(
        migration,
        'CREATE OR REPLACE FUNCTION hr.can_access_branch(',
        'REVOKE ALL ON FUNCTION hr.can_access_branch',
      );
      expect(migration, contains('branch_id uuid NOT NULL'));
      expect(migration, contains('CHECK (delegator_id<>delegate_id)'));
      expect(migration, contains('CHECK (starts_at<ends_at)'));
      expect(migration, contains('CHECK (NOT (\'company.manage\'=ANY(permissions)))'));
      expect(delegateAccess, contains('hr.can_access(p_company_id,p_permission)'));
      expect(delegateAccess, contains('FROM hr.user_branch_role ubr'));
      expect(delegateAccess, isNot(contains('role_delegation')));
      expect(branchAccess, contains('d.revoked_at IS NULL'));
      expect(branchAccess, contains('d.starts_at<=now() AND d.ends_at>now()'));
      expect(branchRoles, contains('hr.can_delegate_branch('));
      expect(branchRoles, contains('startsAt.isBefore(endsAt)'));
      expect(branchRoles, contains("'branch.role_delegation.created'"));
      expect(branchRoles, contains("'branch.role_delegation.revoked'"));
      expect(hostClient, contains(r"'/v1/companies/$company/role-delegations'"));
      expect(hostClient, contains(r"'/v1/companies/$company/role-delegations/$delegationId/revoke'"));
      expect(roleRequest, contains('role-delegations'));
      expect(hostClient, contains("'starts_at': startsAt.toUtc().toIso8601String()"));
      expect(hostClient, contains("'ends_at': endsAt.toUtc().toIso8601String()"));
      expect(companyAccess, contains('role-delegation-create'));
      expect(companyAccess, contains('role-delegation-revoke-'));
    });

    test('approval advances in distinct levels and never applies early', () {
      final decision = _section(
        companyRoles,
        'Future<Map<String, dynamic>> approveRoleChange(',
        'bool _sameRoles(',
      );
      final applyIndex = decision.indexOf('_applyApprovedRoleChange(');
      final finalStage = decision.indexOf('if (approve && completed)');
      expect(decision, contains("row[4] != 'pending_approval'"));
      expect(decision, contains('actor == (row[6] as String)'));
      expect(decision, contains('previousDecision.isNotEmpty'));
      expect(decision, contains('INSERT INTO hr.role_change_approval'));
      expect(finalStage, greaterThanOrEqualTo(0));
      expect(applyIndex, greaterThan(finalStage));
      expect(decision, contains("'role_change_approval_recorded'"));
      expect(decision, contains("'role_change_rejected'"));
      expect(decision, contains('hr.can_delegate_branch('));
      expect(decision, contains('NOT hr.can_access(CAST(@company AS uuid),p.permission)'));
      expect(decision, isNot(contains('hr.can_access_branch(')));
      final approvedApplication = _section(
        companyRoles,
        'Future<void> _applyApprovedRoleChange(',
        'Future<void> _auditWorkflow(',
      );
      expect(approvedApplication, contains('hr.can_delegate_branch('));
      expect(approvedApplication, contains('permission_grant'));
      expect(approvedApplication, isNot(contains('hr.can_access_branch(')));
      expect(roleRequest, contains('role-change-requests'));
      expect(hostClient, contains(r"'/v1/companies/$company/role-change-requests/$requestId/${approve ? 'approve' : 'reject'}'"));
      expect(hostClient, contains("'if-match': '$version'"));
      expect(migration, contains('UNIQUE (request_id,approver_id)'));
      expect(migration, contains('r.requested_by<>role_change_approval.approver_id'));
      expect(migration, contains('prior.approver_id=role_change_approval.approver_id'));
      expect(branchRoles, contains("'status': 'pending_approval'"));
      expect(companyRoles, contains("'status': 'pending_approval'"));
      expect(companyAccess, contains('multi-level approval'));
      expect(companyAccess, contains('role-request-approve-'));
      expect(companyAccess, contains('role-request-reject-'));
    });

    test('pending requests remain separate from active role assignments', () {
      final companyUpdate = _section(
        companyRoles,
        'Future<Map<String, dynamic>> replaceMemberRoles(',
        'Future<Map<String, dynamic>> roleApprovalPolicies(',
      );
      final branchUpdate = _section(
        branchRoles,
        'Future<Map<String, dynamic>> replaceMemberRoles(',
        'bool _sameRoles(',
      );
      final decision = _section(
        companyRoles,
        'Future<Map<String, dynamic>> approveRoleChange(',
        'bool _sameRoles(',
      );
      expect(companyUpdate, contains('INSERT INTO hr.role_change_request'));
      expect(branchUpdate, contains('INSERT INTO hr.role_change_request'));
      final branchPermissionCeiling = _section(
        branchUpdate,
        'final unauthorized = await tx.execute(',
        'if (unauthorized.single[0] == true)',
      );
      expect(branchPermissionCeiling, contains('hr.can_delegate_branch('));
      expect(branchPermissionCeiling, isNot(contains('hr.can_access_branch(')));
      expect(companyUpdate, contains("'status': 'pending_approval'"));
      expect(branchUpdate, contains("'status': 'pending_approval'"));
      final companyRequestReturn = companyUpdate.indexOf("'status': 'pending_approval'");
      final companyRoleDelete = companyUpdate.indexOf('DELETE FROM hr.user_company_role');
      final branchRequestReturn = branchUpdate.indexOf("'status': 'pending_approval'");
      final branchRoleDelete = branchUpdate.indexOf('DELETE FROM hr.user_branch_role');
      expect(companyRoleDelete, greaterThan(companyRequestReturn));
      expect(branchRoleDelete, greaterThan(branchRequestReturn));
      expect(decision, contains('_applyApprovedRoleChange'));
      expect(migration, contains('CREATE TRIGGER role_change_request_guard'));
    });

    test('administrator protection, idempotency, scope and audit remain enforced', () {
      expect(companyRoles, contains('FinalCompanyAdministratorConflict'));
      expect(companyRoles, contains('currentRoles.contains(\'administrator\')'));
      expect(companyRoles, contains('count(*) FILTER (WHERE u.disabled_at IS NULL)'));
      expect(companyRoles, contains('authorizationGate: AuthorizationGate('));
      expect(companyRoles, contains('scopePermissions: const [\'company.manage\']'));
      expect(companyRoles, contains("'role_change_requested'"));
      expect(companyRoles, contains("'role_change_approval_recorded'"));
      expect(branchRoles, contains('scopeBranches: [branch]'));
      expect(branchRoles, contains('scopePermissions: [\'company.manage\']'));
      expect(branchRoles, contains("'branch.member.roles_change_requested'"));
      expect(migration, contains('UNIQUE (company_id,operation_id)'));
      expect(migration, contains('CREATE POLICY role_change_approval_insert'));
      expect(roleRequest, contains("jsonReply(request.response, 409"));
      expect(roleRequest, contains("jsonReply(request.response, 403"));
    });
  });
}
