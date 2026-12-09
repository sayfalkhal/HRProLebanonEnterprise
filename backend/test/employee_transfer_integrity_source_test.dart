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
  final data = File('lib/src/data/employees.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_request.dart')
      .readAsStringSync();
  final operations = File('lib/src/application/idempotent_operations.dart')
      .readAsStringSync();
  final placement = File('../db/migrations/010_employees.sql')
      .readAsStringSync();

  group('T027 employee transfer integrity source coverage (NOT RUN)', () {
    test('transfer is versioned, company-bound, and checks the expected source', () {
      final transfer = _section(
        data,
        'Future<Map<String, dynamic>> transfer({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      expect(transfer, contains("permission: 'employee.manage'"));
      expect(transfer, contains('operations.apply('));
      expect(transfer, contains("'employee.transfer'"));
      expect(transfer, contains('expectedSourceBranch'));
      expect(transfer, contains('version'));
      expect(transfer, contains('AND company_id=CAST(@company AS uuid) AND version=@version'));
      expect(transfer, contains('AND archived_at IS NULL FOR UPDATE'));
      expect(transfer, contains("previous['branch_id'] != expectedSourceBranch"));
      expect(transfer, contains("previous['status'] == 'terminated'"));
      expect(transfer, contains('scopeBranches: expectedSourceBranch == null || branch == null'));
      expect(transfer, contains(': [expectedSourceBranch, branch]'));
    });

    test('request requires explicit source, target, and nullable department fields', () {
      final route = _section(
        request,
        "if (request.method == 'PATCH' &&\n          action == 'transfer'",
        "if (request.method == 'PATCH' && action == 'status'",
      );
      expect(route, contains("body.containsKey('source_branch_id')"));
      expect(route, contains("body.containsKey('branch_id')"));
      expect(route, contains("body.containsKey('organization_unit_id')"));
      expect(route, contains("optionalId('source_branch_id')"));
      expect(route, contains("optionalId('branch_id')"));
      expect(route, contains("optionalId('organization_unit_id')"));
      expect(route, contains('organizationUnit: optionalId'));
    });

    test('effective date accepts only a real ISO calendar date and defaults when omitted', () {
      final route = _section(
        request,
        "if (request.method == 'PATCH' &&\n          action == 'transfer'",
        "if (request.method == 'PATCH' && action == 'status'",
      );
      expect(route, contains("body.containsKey('effective_from')"));
      expect(route, contains(r"RegExp(r'^\d{4}-\d{2}-\d{2}$')"));
      expect(route, contains('DateTime.tryParse(value)?.toIso8601String().substring(0, 10) !=\n                  value'));
      expect(route, contains("value.startsWith('0000-')"));
      expect(request, contains("'22008'"));
      expect(route, contains('effectiveFrom: effectiveFrom'));
      expect(route, contains("String? effectiveFrom;"));

      final transfer = _section(
        data,
        'Future<Map<String, dynamic>> transfer({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      expect(transfer, contains('COALESCE(CAST(@effective AS date),CURRENT_DATE)'));
      expect(transfer, contains('effectiveFrom'));
      expect(transfer, contains("record['effective_from'] = effectiveDate"));
    });

    test('source and target branch scopes are both supplied when assigned; null endpoints require company scope', () {
      final transfer = _section(
        data,
        'Future<Map<String, dynamic>> transfer({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      expect(transfer, contains('scopeBranches: expectedSourceBranch == null || branch == null'));
      expect(transfer, contains(': [expectedSourceBranch, branch]'));
      expect(transfer, contains('permission: \'employee.manage\''));
      final companyPermission = _section(
        operations,
        'if (resolvedScopes == null) {',
        'final digestInput =',
      );
      expect(companyPermission, contains('hr.can_access(CAST(@company AS uuid),scope.permission)'));
      final branchPermission = _section(
        operations,
        'SELECT COALESCE(bool_and(hr.can_access_branch(',
        'if (allowed.single[0] != true) throw const OperationDenied();',
      );
      expect(branchPermission, contains('FROM unnest(CAST(@branches AS uuid[])) AS branch(branch_id)'));
      expect(branchPermission, contains('bool_and(hr.can_access_branch'));
    });

    test('database placement guard rejects cross-company and mismatched branch units', () {
      final guard = _section(
        placement,
        'CREATE FUNCTION hr.guard_employee_placement()',
        'REVOKE ALL ON FUNCTION hr.guard_employee_placement()',
      );
      expect(guard, contains('NEW.company_id'));
      expect(guard, contains('NEW.branch_id'));
      expect(guard, contains('NEW.organization_unit_id'));
      expect(guard, contains('company_id=NEW.company_id'));
      expect(guard, contains('archived_at IS NULL'));
      expect(guard, contains('unit branch mismatch'));
      expect(placement, contains('FOREIGN KEY(company_id, organization_unit_id)'));
      expect(placement, contains('BEFORE INSERT OR UPDATE OF branch_id,organization_unit_id'));
    });

    test('successful move increments version and retains history plus source/destination audit details', () {
      final transfer = _section(
        data,
        'Future<Map<String, dynamic>> transfer({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      expect(transfer, contains('version=version+1'));
      expect(transfer, contains("'transferred'"));
      expect(transfer, contains('_history('));
      expect(transfer, contains('_audit('));
      expect(transfer, contains("'employee.transferred'"));
      expect(transfer, contains("'effective_from': effectiveDate"));
      expect(transfer, contains("'from': {"));
      expect(transfer, contains("'to': {"));
      expect(transfer, contains("'branch_id': previous['branch_id']"));
      expect(transfer, contains("'organization_unit_id': previous['organization_unit_id']"));
      expect(transfer, contains("'branch_id': record['branch_id']"));
      expect(transfer, contains("'organization_unit_id': record['organization_unit_id']"));
      expect(data, contains('INSERT INTO hr.employee_history'));
      expect(data, contains('INSERT INTO hr.audit_event'));
    });
  });
}
