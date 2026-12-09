import 'dart:io';

import 'package:test/test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  final host = _read('lib/data/host_client.dart');
  final branchRecord = _read('lib/data/branch_record.dart');
  final api = _read('../backend/lib/src/infrastructure/api.dart');
  final store = _read('../backend/lib/src/data/store.dart');
  final branches = _read('../backend/lib/src/data/branches.dart');
  final employees = _read('../backend/lib/src/data/employees.dart');
  final companyRequest =
      _read('../backend/lib/src/infrastructure/company_request.dart');
  final branchRequest =
      _read('../backend/lib/src/infrastructure/branch_request.dart');
  final employeeRequest =
      _read('../backend/lib/src/infrastructure/employee_request.dart');
  final contractRequest =
      _read('../backend/lib/src/infrastructure/employee_contract_request.dart');
  final companyRoles =
      _read('../backend/lib/src/infrastructure/company_role_request.dart');
  final branchRoles =
      _read('../backend/lib/src/infrastructure/branch_role_request.dart');
  final companyRoleData = _read('../backend/lib/src/data/company_roles.dart');
  final branchRoleData = _read('../backend/lib/src/data/branch_roles.dart');
  final companyProfile = _read('lib/presentation/company_profile.dart');
  final branchDirectory = _read('lib/presentation/branch_directory.dart');
  final employeeDirectory = _read('lib/presentation/employee_directory.dart');
  final employeeContracts = _read('lib/presentation/employee_contracts.dart');
  final companyAccess = _read('lib/presentation/company_access.dart');

  group('HR desktop/backend integration source contracts (NOT RUN)', () {
    test('company directory fields and profile writes agree with the API', () {
      expect(host, contains("_request('GET', '/v1/companies'"));
      expect(host, contains("body['companies']"));
      expect(host, contains(r"row['name_$locale']"));
      expect(host, contains("row['can_manage']"));
      expect(host, contains("row['can_read_sensitive']"));
      expect(store, contains("'companies': rows.map((row) => row.toColumnMap()).toList()"));
      expect(store, contains("'can_create': creator.single[0]"));
      expect(store, contains('name_ar,name_en,name_fr,version'));
      expect(store, contains('AS can_manage'));
      expect(store, contains('AS can_read_sensitive'));
      expect(api, contains("('GET', '/v1/companies')"));
      expect(api, contains('await store.companyDirectory(user)'));

      expect(host, contains(r"company == null ? '/v1/companies' : '/v1/companies/${company.id}'"));
      expect(host, contains("'x-operation-id': operation"));
      expect(host, contains(r"'if-match': '${company.version}'"));
      expect(companyRequest, contains("('POST', null) => 'create'"));
      expect(companyRequest, contains("('PUT', String()) => 'edit'"));
      expect(companyRequest, contains('expectedVersion(request)'));
      expect(companyRequest, contains("{'company': row}"));
      expect(companyRequest, contains("'method_not_allowed'"));
      expect(companyProfile, contains('.writeCompany('));
      expect(companyProfile, contains('ApiFailure.forbidden'));
      expect(companyProfile, contains('ApiFailure.conflict'));
    });

    test('branch parsing, listing, mutation, and archival use the same contract', () {
      expect(branchRecord, contains("json['id'] as String"));
      expect(branchRecord, contains("json['version'] as int"));
      expect(branchRecord, contains("json['archived'] as bool"));
      expect(branchRecord, contains(r"json['name_$lang'] as String"));
      expect(branches, contains("'id::text, code, name_ar, name_en, name_fr, version, archived_at IS NOT NULL AS archived'"));
      expect(host, contains(r"'/v1/companies/$company/branches'"));
      expect(host, contains("body['branches']"));
      expect(host, contains("body['can_manage']"));
      expect(branchRequest, contains(r"'/v1/companies/($directoryUuid)/branches(?:/($directoryUuid))?'"));
      expect(branchRequest, contains("'branches': result.items"));
      expect(branchRequest, contains("'can_manage': result.canManage"));
      expect(branchRequest, contains("{'branch': record}"));
      expect(branchRequest, contains('expectedVersion(request)'));
      expect(branchRequest, contains("'branch_has_active_employees'"));
      expect(host, contains("branch == null ? 'POST' : 'PUT'"));
      expect(host, contains(r"'/v1/companies/$company/branches/${branch.id}'"));
      expect(branchDirectory, contains('.listBranches(token, companyId)'));
      expect(branchDirectory, contains('.archiveBranch(token, company.id, branch'));
      expect(branchDirectory, contains("code: 'branch_has_active_employees'"));
    });

    test('employee list projection and versioned writes align with request responses', () {
      expect(host, contains(r"'/v1/companies/$company/employees'"));
      expect(host, contains("body['employees']"));
      expect(host, contains("body['branches']"));
      expect(host, contains("body['organization_units']"));
      expect(host, contains("row['employee_no'] as String"));
      expect(host, contains("row['branch_id'] as String?"));
      expect(host, contains("row['version'] as int"));
      expect(employees, contains('e.employee_no,e.status,e.hire_date::text'));
      expect(employees, contains('e.branch_id::text,e.organization_unit_id::text,e.version'));
      expect(employeeRequest, contains("'employees': result.items"));
      expect(employeeRequest, contains("'branches': result.branches"));
      expect(employeeRequest, contains("'organization_units': result.organizationUnits"));
      expect(employeeRequest, contains("'can_read_sensitive': result.canReadSensitive"));
      expect(employeeRequest, contains(r"'/v1/companies/($directoryUuid)/employees"));
      expect(employeeRequest, contains('expectedVersion(request)'));
      expect(employeeRequest, contains("{'employee': record}"));
      expect(employeeRequest, contains("'method_not_allowed'"));
      expect(employeeDirectory, contains('ref.read(hostProvider)'));
      expect(employeeDirectory, contains('ApiFailure.forbidden'));
      expect(employeeDirectory, contains('ApiFailure.conflict'));
    });

    test('contract list, revisions, renewal, approval, and status use backend routes', () {
      expect(host, contains(r"'/v1/companies/$company/employees/${employee.id}/contracts'"));
      expect(host, contains("body['contracts']"));
      expect(host, contains("body['contract']"));
      expect(host, contains("body['revisions']"));
      expect(host, contains(r"/contracts/${contract['id']}/revisions"));
      expect(host, contains(r"/contracts/${sourceContract['id']}/renewals"));
      expect(host, contains(r"'source_version': sourceContract['version']"));
      expect(host, contains(r"/contracts/${contract['id']}/approvals"));
      expect(host, contains(r"/contracts/${contract['id']}/status"));
      expect(host, contains(r"'if-match': '${contract['version']}'"));
      expect(contractRequest, contains(r"/employees/($directoryUuid)/contracts(?:/($directoryUuid)"));
      expect(contractRequest, contains("'contracts': await contracts.list("));
      expect(contractRequest, contains("'revisions': await contracts.revisions("));
      expect(contractRequest, contains('expectedVersion(request)'));
      expect(contractRequest, contains("action == 'renewals'"));
      expect(contractRequest, contains("action == 'approvals'"));
      expect(employeeContracts, contains('.employeeContracts('));
      expect(employeeContracts, contains('.renewEmployeeContract('));
      expect(employeeContracts, contains('.employeeContractApproval('));
      expect(employeeContracts, contains('ApiFailure.forbidden'));
      expect(employeeContracts, contains('ApiFailure.conflict'));
    });

    test('company and branch permission clients match scoped backend handlers', () {
      expect(host, contains(r"'/v1/companies/$company/roles'"));
      expect(host, contains(r"'/v1/companies/$company/members'"));
      expect(host, contains(r"'/v1/companies/$company/branches/$branch/role-assignments'"));
      expect(host, contains(r"'/v1/companies/$company/branches/$branch/members/${member.userId}/roles'"));
      expect(host, contains("body['role_version'] as int"));
      expect(host, contains("body['branch_id'] != branch"));
      expect(companyRoles, contains("'roles': result.items"));
      expect(companyRoles, contains("'members': result.items"));
      expect(companyRoleData, contains("'role_version': updated.single[0]"));
      expect(companyRoles, contains("'last_administrator'"));
      expect(branchRoles, contains("'assignments': result.assignments"));
      expect(branchRoles, contains("'branch_id': branch"));
      expect(branchRoles, contains("'role_assignment_conflict'"));
      expect(branchRoles, contains('expectedVersion(request)'));
      expect(branchRoleData, contains("'branch_id': branch"));
      expect(branchRoleData, contains("'roles': roles"));
      expect(branchRoleData, contains("'version': nextVersion"));
      expect(companyAccess, contains('.companyRoles(token, widget.company.id)'));
      expect(companyAccess, contains('.companyMembers('));
      expect(companyAccess, contains('.branchRoleAssignments('));
      expect(companyAccess, contains('.updateCompanyMemberRoles('));
      expect(companyAccess, contains('.updateBranchMemberRoles('));
      expect(companyAccess, contains('ApiFailure.forbidden'));
      expect(companyAccess, contains('ApiFailure.conflict'));
    });

    test('desktop HTTP failures retain authorization and conflict categories', () {
      expect(host, contains('response.statusCode == 401'));
      expect(host, contains('response.statusCode == 403'));
      expect(host, contains('response.statusCode == 409'));
      expect(host, contains('response.statusCode == 429'));
      expect(host, contains('ApiFailure.forbidden'));
      expect(host, contains('ApiFailure.conflict'));
      expect(companyRequest, contains("{'error': 'forbidden'}"));
      expect(branchRequest, contains("{'error': 'forbidden'}"));
      expect(employeeRequest, contains("{'error': 'forbidden'}"));
      expect(contractRequest, contains("{'error': 'forbidden'}"));
      expect(companyRoles, contains("{'error': 'forbidden'}"));
      expect(branchRoles, contains("{'error': 'forbidden'}"));
      expect(api, contains("{'error': 'not_found'}"));
    });
  });
}
