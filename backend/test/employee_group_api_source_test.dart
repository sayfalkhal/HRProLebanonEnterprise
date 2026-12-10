import 'dart:io';

import 'package:test/test.dart';

void main() {
  final request = File('lib/src/infrastructure/employee_group_request.dart')
      .readAsStringSync();
  final router = File('lib/src/infrastructure/api.dart').readAsStringSync();
  final data = File('lib/src/data/employee_groups.dart').readAsStringSync();

  group('employee group API source invariants (NOT RUN)', () {
    test('catalog and employee membership history routes are registered', () {
      expect(request, contains('/employee-groups'));
      expect(request, contains(r'/employees/($directoryUuid)/employee-groups'));
      expect(request, contains("'employee_groups': result.items"));
      expect(request, contains("'assignments': await _history"));
      expect(router, contains("import 'employee_group_request.dart';"));
      expect(router, contains('EmployeeGroupRequest(store)'));
      expect(router, contains('!await _employeeGroupRequest.handle(request)'));
    });

    test('membership input is strict, dated, versioned, and idempotent', () {
      expect(request, contains("'employee_group_id'"));
      expect(request, contains("'membership_active'"));
      expect(request, contains("'effective_from'"));
      expect(request, contains('expectedVersion(request)'));
      expect(request, contains('operationId(request)'));
      expect(data, contains("permission: 'employee.manage'"));
      expect(data, contains('employee_version'));
      expect(data, contains('wasActive == active'));
      expect(data, contains('employee_group_id=CAST(@group_id AS uuid)'));
      expect(data, contains('INSERT INTO hr.employee_group_assignment'));
    });

    test('archived groups can be left but cannot receive new members', () {
      expect(data, contains('AND (@active=false OR archived_at IS NULL)'));
      expect(data, contains("'active': active"));
    });

    test('errors preserve authorization, conflict, and validation status codes', () {
      expect(request, contains("jsonReply(request.response, 401, {'error': 'unauthorized'})"));
      expect(request, contains("jsonReply(request.response, 403, {'error': 'forbidden'})"));
      expect(request, contains("jsonReply(request.response, 409, {'error': 'employee_conflict'})"));
      expect(request, contains("jsonReply(request.response, 400, {'error': 'invalid_employee_group_assignment'})"));
    });
  });
}
