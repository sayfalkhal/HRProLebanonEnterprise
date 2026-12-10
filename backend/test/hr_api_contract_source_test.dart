import 'dart:io';

import 'package:test/test.dart';

void main() {
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();
  final input = File('lib/src/infrastructure/directory_input.dart')
      .readAsStringSync();
  final companyRequest = File('lib/src/infrastructure/company_request.dart')
      .readAsStringSync();
  final branchRequest = File('lib/src/infrastructure/branch_request.dart')
      .readAsStringSync();
  final employeeRequest = File('lib/src/infrastructure/employee_request.dart')
      .readAsStringSync();
  final contractRequest = File(
    'lib/src/infrastructure/employee_contract_request.dart',
  ).readAsStringSync();
  final companyRoleRequest = File(
    'lib/src/infrastructure/company_role_request.dart',
  ).readAsStringSync();
  final branchRoleRequest = File(
    'lib/src/infrastructure/branch_role_request.dart',
  ).readAsStringSync();
  final branches = File('lib/src/data/branches.dart').readAsStringSync();
  final employees = File('lib/src/data/employees.dart').readAsStringSync();
  final contracts = File('lib/src/data/employee_contracts.dart')
      .readAsStringSync();

  group('HR API contract source invariants (NOT RUN)', () {
    test('shared directory inputs use the API version and operation headers', () {
      expect(input, contains("request.headers.value('x-operation-id')"));
      expect(input, contains("request.headers.value('if-match')"));
      expect(input, contains("value < 1 || value > 2147483647"));
      expect(input, contains("for (final lang in ['ar', 'en', 'fr'])"));
      expect(input, contains("'name_\$lang'"));
      expect(input, contains("fields['currency'] = currency"));
      expect(input, contains("'tax_number'"));
      expect(input, contains('bytes.length + chunk.length > 8192'));
    });

    test('company and branch routes retain their response envelopes and errors', () {
      expect(companyRequest, contains(r"'/v1/companies(?:/($directoryUuid))?\$'"));
      expect(companyRequest, contains("{'company': row}"));
      expect(companyRequest, contains("id == null ? 201 : 200"));
      expect(companyRequest, contains("{'error': 'unauthorized'}"));
      expect(companyRequest, contains("{'error': 'method_not_allowed'}"));
      expect(companyRequest, contains("{'error': 'forbidden'}"));
      expect(companyRequest, contains("{'error': 'company_conflict'}"));
      expect(companyRequest, contains('expectedVersion(request)'));
      expect(companyRequest, contains('directoryFields(request, company: true)'));

      expect(branchRequest, contains(r"'/v1/companies/($directoryUuid)/branches"));
      expect(branchRequest, contains("'branches': result.items"));
      expect(branchRequest, contains("'can_manage': result.canManage"));
      expect(branchRequest, contains("{'branch': record}"));
      expect(branchRequest, contains('company: company'));
      expect(branchRequest, contains('branch: branch'));
      expect(branchRequest, contains('version: version!'));
      expect(branchRequest, contains("{'error': 'branch_has_active_employees'}"));
      expect(branchRequest, contains("{'error': 'branch_conflict'}"));
    });

    test('employee and contract routes use scoped IDs, version headers, and stable keys', () {
      expect(employeeRequest, contains(r"'/v1/companies/($directoryUuid)/employees"));
      expect(employeeRequest, contains("'employees': result.items"));
      expect(employeeRequest, contains("'branches': result.branches"));
      expect(employeeRequest, contains("'organization_units': result.organizationUnits"));
      expect(employeeRequest, contains("'can_read_sensitive': result.canReadSensitive"));
      expect(employeeRequest, contains("{'employee': record}"));
      expect(employeeRequest, contains("'history': await employees.history"));
      expect(employeeRequest, contains('operation: operationId(request)'));
      expect(employeeRequest, contains('version: expectedVersion(request)'));
      expect(employeeRequest, contains('requireSourceBranch: true'));
      expect(employeeRequest, contains('requireDestinationBranch: true'));
      expect(employeeRequest, contains("{'error': 'invalid_request'}"));

      expect(contractRequest, contains(r"'/v1/companies/($directoryUuid)/employees/($directoryUuid)/contracts"));
      expect(contractRequest, contains("'contracts': await contracts.list"));
      expect(contractRequest, contains("'revisions': await contracts.revisions"));
      expect(contractRequest, contains("{'contract': created}"));
      expect(contractRequest, contains("{'revision': revision}"));
      expect(contractRequest, contains("{'approval': changed}"));
      expect(contractRequest, contains('employee: employee'));
      expect(contractRequest, contains('company: company'));
      expect(contractRequest, contains('expectedVersion(request)'));
      expect(contractRequest, contains("{'error': 'forbidden'}"));
      expect(contractRequest, contains("{'error': 'employee_conflict'}"));
    });

    test('company and branch role assignment payloads are scoped and bounded', () {
      expect(companyRoleRequest, contains(r"'/v1/companies/($directoryUuid)/roles'"));
      expect(companyRoleRequest, contains("'roles': result.items"));
      expect(companyRoleRequest, contains("'members': result.items"));
      expect(companyRoleRequest, contains("final value = body['roles']"));
      expect(companyRoleRequest, contains('roles: selectedRoles'));
      expect(companyRoleRequest, contains('version: expectedVersion(request)'));
      expect(companyRoleRequest, contains('value.length > 64'));
      expect(companyRoleRequest, contains('selected.contains(item)'));
      expect(companyRoleRequest, contains("{'error': 'last_administrator'}"));
      expect(companyRoleRequest, contains("{'error': 'member_not_found'}"));

      expect(branchRoleRequest, contains(r"'/v1/companies/($directoryUuid)/branches/($directoryUuid)/role-assignments'"));
      expect(branchRoleRequest, contains("'branch_id': branch"));
      expect(branchRoleRequest, contains("'assignments': result.assignments"));
      expect(branchRoleRequest, contains("'roles': result.roles"));
      expect(branchRoleRequest, contains('company: company'));
      expect(branchRoleRequest, contains('branch: branch'));
      expect(branchRoleRequest, contains('member: member'));
      expect(branchRoleRequest, contains("{'error': 'branch_not_found'}"));
      expect(branchRoleRequest, contains("{'error': 'role_assignment_conflict'}"));
    });

    test('router and data queries preserve handler registration and tenant scoping', () {
      for (final handler in [
        '_companyRequest.handle(request)',
        '_branchRequest.handle(request)',
        '_employeeRequest.handle(request)',
        '_employeeContractRequest.handle(request)',
        '_companyRoleRequest.handle(request)',
        '_branchRoleRequest.handle(request)',
      ]) {
        expect(api, contains(handler), reason: 'unregistered handler: $handler');
      }

      expect(branches, contains('company_id=CAST(@company AS uuid)'));
      expect(branches, contains("'branch.manage'"));
      expect(branches, contains('hr.can_access_branch'));
      expect(employees, contains('WHERE e.company_id=CAST(@company AS uuid)'));
      expect(employees, contains('hr.can_access_branch'));
      expect(contracts, contains("'employee.read_sensitive'"));
      expect(contracts, contains('WHERE c.company_id=CAST(@company AS uuid) AND c.employee_id=CAST(@employee AS uuid)'));
    });
  });
}
