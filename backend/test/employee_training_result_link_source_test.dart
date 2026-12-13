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
  final data = File('lib/src/data/employee_training.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_training_request.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/117_training_catalog_sessions.sql')
      .readAsStringSync();

  group('employee training result link source coverage (NOT RUN)', () {
    test('POST accepts an omitted or null link and validates a provided UUID', () {
      final createRoute = sourceSection(
        request,
        "if (request.method == 'POST' && record == null) {",
        "if (request.method == 'PATCH' && record != null && action == 'status') {",
      );
      final parser = sourceSection(
        request,
        'String? _optionalSessionResultId(Object? value) {',
        'Map<String, dynamic> _details(Object? value) {',
      );

      expect(createRoute, contains("body['session_result_id']"));
      expect(createRoute, contains('sessionResultId: sessionResultId'));
      expect(parser, contains('if (value == null) return null;'));
      expect(parser, contains('value is! String'));
      expect(parser, contains('RegExp(\'^\$directoryUuid\\$\', caseSensitive: false)'));
      expect(parser, contains('return value.toLowerCase();'));
      expect(parser, contains("throw const FormatException('Invalid session result ID')"));
    });

    test('the data layer rechecks approval and exact company and employee scope', () {
      final record = sourceSection(
        data,
        'Future<Map<String, dynamic>> record({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      final lookup = sourceSection(
        record,
        'final results = await tx.execute(',
        'final linkedRecords = await tx.execute(',
      );

      expect(record, contains('String? sessionResultId'));
      expect(lookup, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(lookup, contains('AND employee_id=CAST(@employee AS uuid)'));
      expect(lookup, contains('AND id=CAST(@session_result AS uuid)'));
      expect(lookup, contains("AND review_status='approved'"));
      expect(lookup, contains('FOR SHARE'));
      expect(lookup, contains("'company': company"));
      expect(lookup, contains("'employee': employee"));
      expect(lookup, contains("'session_result': sessionResultId"));
      expect(record, contains('if (results.isEmpty) throw const OperationConflict();'));
    });

    test('duplicate links are rejected and remain protected against races', () {
      final record = sourceSection(
        data,
        'Future<Map<String, dynamic>> record({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      final duplicateLookup = sourceSection(
        record,
        'final linkedRecords = await tx.execute(',
        'final id = _uuidV4();',
      );
      final insert = sourceSection(
        record,
        'try {\n        await tx.execute(',
        '} on ServerException catch (error) {',
      );
      final duplicateRace = sourceSection(
        record,
        '} on ServerException catch (error) {',
        'await _history(',
      );

      expect(duplicateLookup, contains('FROM hr.employee_training_record'));
      expect(duplicateLookup, contains('AND session_result_id=CAST(@session_result AS uuid)'));
      expect(duplicateLookup, contains('if (linkedRecords.isNotEmpty) throw const OperationConflict();'));
      expect(insert, contains('created_by,session_result_id'));
      expect(insert, contains('CAST(@session_result AS uuid)'));
      expect(insert, contains("'session_result': sessionResultId"));
      expect(duplicateRace, contains('sessionResultId != null && error.code == \'23505\''));
      expect(duplicateRace, contains('throw const OperationConflict();'));
      expect(migration, contains('employee_training_session_result_unique'));
      expect(migration, contains('WHERE session_result_id IS NOT NULL'));
    });

    test('linking preserves existing employee authorization and idempotency', () {
      final record = sourceSection(
        data,
        'Future<Map<String, dynamic>> record({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      final guard = sourceSection(
        record,
        '}) => operations.apply(',
        'final id = _uuidV4();',
      );

      expect(guard, contains("permission: 'employee.manage'"));
      expect(guard, contains('scopeEmployee: employee'));
      expect(guard, contains("scopePermissions: ['employee.manage', 'employee.read_sensitive']"));
      expect(guard, contains('await _requireSensitive(tx, company, employee);'));
      expect(guard, contains('AND id=CAST(@employee AS uuid) AND archived_at IS NULL'));
      expect(guard, contains('AND status IN (\'active\',\'suspended\') AND version=@version FOR UPDATE'));
      expect(guard, contains("'employee.training.record'"));
      expect(guard, contains('sessionResultId,'));
    });

    test('result lookup remains under the existing result-read RLS policy', () {
      final record = sourceSection(
        data,
        'Future<Map<String, dynamic>> record({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      final lookup = sourceSection(
        record,
        'final results = await tx.execute(',
        'final linkedRecords = await tx.execute(',
      );
      final readPolicy = sourceSection(
        migration,
        'CREATE POLICY training_result_read ON hr.training_result FOR SELECT',
        'CREATE POLICY training_result_create ON hr.training_result FOR INSERT',
      );

      expect(lookup, contains('tx.execute('));
      expect(lookup, isNot(contains('row_security')));
      expect(lookup, isNot(contains('SECURITY DEFINER')));
      expect(readPolicy, contains("hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')"));
      expect(readPolicy, contains("hr.can_access(s.company_id,'training.attendance')"));
      expect(readPolicy, contains("hr.can_access(s.company_id,'training.review')"));
      expect(readPolicy, contains('hr.can_access_branch(s.company_id,s.branch_id'));
    });

    test('the created response and encrypted history retain the relation without weakening audit', () {
      final record = sourceSection(
        data,
        'Future<Map<String, dynamic>> record({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      final insertAndHistory = sourceSection(
        record,
        'final encrypted = await cipher.encrypt(',
        'return {\n        \'id\': id,',
      );
      final response = sourceSection(
        record,
        'return {\n        \'id\': id,',
        '};\n    },',
      );

      expect(insertAndHistory, contains('final encrypted = await cipher.encrypt('));
      expect(insertAndHistory, contains('payload_ciphertext'));
      expect(insertAndHistory, contains("await _history("));
      expect(insertAndHistory, contains("'session_result_id': sessionResultId"));
      expect(insertAndHistory, contains("action: 'employee.training_recorded'"));
      expect(insertAndHistory, contains("changed: 'training'"));
      expect(response, contains("'session_result_id': sessionResultId"));
      expect(response, contains("'details': details"));
    });

    test('status response preserves the existing session result relation', () {
      final status = sourceSection(
        data,
        'Future<Map<String, dynamic>> setStatus({',
        'Future<List<Map<String, dynamic>>> history({',
      );
      expect(status, contains('session_result_id::text'));
      expect(status, contains("'session_result_id': rows.single[8]"));
    });

    test('out-of-scope or unapproved results use the existing generic conflict response', () {
      expect(request, contains('} on OperationConflict {'));
      expect(request, contains("jsonReply(request.response, 409, {'error': 'employee_conflict'});"));
      expect(request, isNot(contains("'session_result_id': body['session_result_id']")));
      expect(migration, contains('FOREIGN KEY(company_id,employee_id,session_result_id)'));
      expect(migration, contains("r.review_status='approved'"));
    });
  });
}
