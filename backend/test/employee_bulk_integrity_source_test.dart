import 'dart:io';

import 'package:test/test.dart';

String sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final data = File('lib/src/data/employees.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_request.dart')
      .readAsStringSync();

  group('T031 employee bulk integrity source contracts (NOT RUN)', () {
    test('bulk accepts only create or update with 1 through 500 rows', () {
      final bulkRequest = sourceSection(
        request,
        "if (bulkMatch != null) {",
        "if (request.method == 'GET' && employee == null)",
      );
      expect(bulkRequest, contains("!{'create', 'update'}.contains(mode)"));
      expect(
        bulkRequest,
        contains('rawRows.isEmpty || rawRows.length > 500'),
      );
      expect(bulkRequest, contains("'operation_id'"));
      expect(bulkRequest, contains("if (mode == 'update') 'employee_id'"));
      expect(bulkRequest, contains("if (mode == 'update') 'expected_version'"));
      expect(bulkRequest, contains("'Duplicate operation ID'"));
      expect(bulkRequest, contains("'Duplicate employee target'"));
      expect(bulkRequest, contains('employees.bulk('));
      expect(
        bulkRequest,
        contains("jsonReply(request.response, 200, {'results': results})"),
      );
      expect(bulkRequest, contains("jsonReply(request.response, 400, {'error': 'invalid_request'})"));
      expect(
        request,
        contains("jsonReply(request.response, 403, {'error': 'forbidden'})"),
      );
      expect(
        request,
        contains("jsonReply(request.response, 409, {'error': 'employee_conflict'})"),
      );
    });

    test('normalized duplicate employee numbers are rejected before writes', () {
      final bulkRequest = sourceSection(
        request,
        "if (bulkMatch != null) {",
        "if (request.method == 'GET' && employee == null)",
      );
      expect(bulkRequest, contains('final seenEmployeeNumbers = <String>{};'));
      expect(bulkRequest, contains('final employeeNo = fields.employeeNo;'));
      expect(
        bulkRequest,
        contains('!seenEmployeeNumbers.add(employeeNo)'),
      );
      expect(bulkRequest, contains("'Duplicate employee number'"));
      expect(bulkRequest.indexOf('Duplicate employee number'),
          lessThan(bulkRequest.indexOf('employees.bulk(')));
      expect(request, contains('employeeNo = rawNo.trim().toUpperCase();'));
    });

    test('blank create numbers remain supported and update numbers are required', () {
      final bulkRequest = sourceSection(
        request,
        "if (bulkMatch != null) {",
        "if (request.method == 'GET' && employee == null)",
      );
      expect(bulkRequest, contains('if (employeeNo != null &&'));
      expect(
        bulkRequest,
        contains("if (mode == 'update' && fields.employeeNo == null)"),
      );
      expect(bulkRequest, contains("'Employee number is required'"));
      expect(bulkRequest, contains("'employee_no': employeeNo"));
    });

    test('preflight covers actor permissions and source and destination scope', () {
      final bulk = sourceSection(
        data,
        'Future<List<Map<String, dynamic>>> bulk({',
        'Map<String, dynamic> _bulkReplayResult(',
      );
      expect(bulk, contains('hr.l07_preflight_employee_batch('));
      expect(bulk, contains("final permissions = ['employee.manage', 'employee.read_sensitive'];"));
      expect(bulk, contains("scopePermissions: permissions"));
      expect(bulk, contains("'branches': destinations"));
      expect(bulk, contains("'units': units"));
      expect(bulk, contains('final sourceBranches ='));
      expect(bulk, contains('expected_version'));
      expect(bulk, contains('readOutcomeInTransaction('));
      expect(bulk, contains('if (current.length != rows.length)'));
      expect(bulk, contains("source == null || destination == null"));
      expect(bulk, contains("throw const OperationDenied()"));
    });

    test('duplicate and stale record conflicts reveal no matching employee data', () {
      final bulk = sourceSection(
        data,
        'Future<List<Map<String, dynamic>>> bulk({',
        'Map<String, dynamic> _bulkReplayResult(',
      );
      final failure = sourceSection(
        data,
        'Future<Map<String, dynamic>> _recordBulkFailure(',
        '(String, String)? _classifyBulkFailure(',
      );
      final classifier = sourceSection(
        data,
        '(String, String)? _classifyBulkFailure(',
        'Future<Map<String, dynamic>> transfer({',
      );
      expect(bulk, contains("outcome: 'conflict'"));
      expect(bulk, contains("error: 'employee_conflict'"));
      expect(failure, contains("'error': error"));
      expect(failure, isNot(contains("'employee_no':")));
      expect(failure, isNot(contains("'employee_id':")));
      expect(classifier, contains("'23505' || 'P0409'"));
      expect(classifier, contains("('conflict', 'employee_conflict')"));
      expect(bulk, isNot(contains('SELECT id::text,employee_no')));
      expect(request, contains("{'error': 'employee_conflict'}"));
      expect(request, isNot(contains("'matching_employee'")));
    });

    test('T027 effective transfer date and audit details remain intact', () {
      final transferRequest = sourceSection(
        request,
        "if (request.method == 'PATCH' &&\n          action == 'transfer'",
        "if (request.method == 'PATCH' && action == 'status'",
      );
      final transfer = sourceSection(
        data,
        'Future<Map<String, dynamic>> transfer({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      expect(transferRequest, contains("body.containsKey('effective_from')"));
      expect(transferRequest, contains('effectiveFrom: effectiveFrom'));
      expect(transfer, contains("record['effective_from'] = effectiveDate"));
      expect(transfer, contains("'effective_from': effectiveDate"));
      expect(transfer, contains("'from': {"));
      expect(transfer, contains("'to': {"));
    });
  });
}
