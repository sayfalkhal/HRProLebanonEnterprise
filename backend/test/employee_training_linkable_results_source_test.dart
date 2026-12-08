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

  group('employee training linkable results source coverage (NOT RUN)', () {
    test('the exact endpoint is GET-only and binds the requested company and employee', () {
      expect(
        request,
        contains(
          r"'/v1/companies/($directoryUuid)/employees/($directoryUuid)/training/linkable-results\$'",
        ),
      );
      final handle = sourceSection(
        request,
        'Future<bool> handle(HttpRequest request) async {',
        '} on OperationDenied {',
      );
      expect(handle, contains("request.method == 'GET'"));
      expect(handle, contains('training.linkableResults('));
      expect(handle, contains("'results':"));
      expect(handle, contains('company: company'));
      expect(handle, contains('employee: employee'));
      expect(handle, contains('request.method'));
      expect(handle, contains('405'));
    });

    test('the data query lists only approved unlinked results for this employee', () {
      final list = sourceSection(
        data,
        'Future<List<Map<String, dynamic>>> linkableResults({',
        'Future<Map<String, dynamic>> record({',
      );
      expect(list, contains('await _actor(tx, actor)'));
      expect(list, contains("employee.manage"));
      expect(list, contains("employee.read_sensitive"));
      expect(list, contains('if (access.single[0] != true) throw const OperationDenied();'));
      expect(list, contains('FROM hr.training_result'));
      expect(list, contains('r.company_id=CAST(@company AS uuid)'));
      expect(list, contains('r.employee_id=CAST(@employee AS uuid)'));
      expect(list, contains("r.review_status='approved'"));
      expect(list, contains('NOT EXISTS'));
      expect(list, contains('FROM hr.employee_training_record'));
      expect(list, contains('session_result_id'));
      expect(list, contains("'company': company"));
      expect(list, contains("'employee': employee"));
      expect(list, isNot(contains('INSERT INTO')));
      expect(list, isNot(contains('UPDATE ')));
      expect(list, isNot(contains('DELETE FROM')));
    });

    test('the response has a fixed row limit and only minimal session details', () {
      final list = sourceSection(
        data,
        'Future<List<Map<String, dynamic>>> linkableResults({',
        'Future<Map<String, dynamic>> record({',
      );
      final query = sourceSection(
        list,
        'final rows = await tx.execute(',
        'parameters: {',
      );
      expect(query, contains('LIMIT 100'));
      expect(query, contains('r.id::text'));
      expect(query, contains('r.session_id::text'));
      expect(query, contains('s.starts_at::text'));
      expect(query, contains('s.ends_at::text'));
      expect(query, contains('c.name_ar'));
      expect(query, contains('c.name_en'));
      expect(query, contains('c.name_fr'));
      expect(list, contains("'id': row["));
      expect(list, contains("'session_id': row["));
      expect(list, contains("'starts_at': row["));
      expect(list, contains("'ends_at': row["));
      expect(list, contains("'course_name':"));
      expect(list, contains("'ar': row["));
      expect(list, contains("'en': row["));
      expect(list, contains("'fr': row["));
    });

    test('result and employee private fields are not selected or returned', () {
      final list = sourceSection(
        data,
        'Future<List<Map<String, dynamic>>> linkableResults({',
        'Future<Map<String, dynamic>> record({',
      );
      final query = sourceSection(
        list,
        'final rows = await tx.execute(',
        'parameters: {',
      );
      for (final privateField in [
        'result_ciphertext',
        'follow_up_ciphertext',
        'payload_ciphertext',
        'employee_name',
        'email',
        'phone',
      ]) {
        expect(query, isNot(contains(privateField)));
        expect(list, isNot(contains("'$privateField':")));
      }
      expect(query, contains('tx.execute('));
      expect(query, isNot(contains('SECURITY DEFINER')));
      expect(query, isNot(contains('row_security'));
    });

    test('authorization and query rely on company and branch training RLS', () {
      final list = sourceSection(
        data,
        'Future<List<Map<String, dynamic>>> linkableResults({',
        'Future<Map<String, dynamic>> record({',
      );
      expect(list, contains('hr.employee_has_access'));
      expect(list, contains('tx.execute('));
      expect(list, contains('JOIN hr.training_session'));
      expect(list, contains('LEFT JOIN hr.training_course'));

      final resultReadPolicy = sourceSection(
        migration,
        'CREATE POLICY training_result_read ON hr.training_result FOR SELECT',
        'CREATE POLICY training_result_create ON hr.training_result FOR INSERT',
      );
      final sessionReadPolicy = sourceSection(
        migration,
        'CREATE POLICY training_session_read ON hr.training_session FOR SELECT',
        'CREATE POLICY training_session_create ON hr.training_session FOR INSERT',
      );
      final courseReadPolicy = sourceSection(
        migration,
        'CREATE POLICY training_course_read ON hr.training_course FOR SELECT',
        'CREATE POLICY training_course_create ON hr.training_course FOR INSERT',
      );
      expect(resultReadPolicy, contains('employee.read_sensitive'));
      expect(resultReadPolicy, contains('training.attendance'));
      expect(resultReadPolicy, contains('training.review'));
      expect(resultReadPolicy, contains('hr.can_access_branch'));
      expect(sessionReadPolicy, contains('hr.can_access_branch'));
      expect(sessionReadPolicy, contains('training.attendance'));
      expect(sessionReadPolicy, contains('training.review'));
      expect(courseReadPolicy, contains('training.read'));
      expect(courseReadPolicy, contains('training.manage'));
      expect(courseReadPolicy, contains('training.review'));
    });

    test('existing employee training list and create routes remain available', () {
      expect(
        request,
        contains("if (request.method == 'GET' && record == null)"),
      );
      expect(
        request,
        contains("if (request.method == 'POST' && record == null)"),
      );
      expect(request, contains('training.list('));
      expect(request, contains('training.record('));
    });
  });
}
