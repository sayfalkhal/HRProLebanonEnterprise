import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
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

  group('F46 linked session result source coverage (NOT RUN)', () {
    test('training list returns the nullable result link under the existing employee read gate', () {
      final list = section(
        data,
        'Future<List<Map<String, dynamic>>> list({',
        'Future<Map<String, dynamic>> record({',
      );
      final sensitiveGate = list.indexOf('await _requireSensitive(tx, company, employee)');
      final query = list.indexOf('final rows = await tx.execute(');
      expect(sensitiveGate, isNonNegative);
      expect(query, greaterThan(sensitiveGate));
      expect(list, contains("SELECT id::text,training_type,status,starts_on::text,ends_on::text,"));
      expect(list, contains('duration_hours,version,created_at::text,payload_ciphertext,'));
      expect(list, contains('session_result_id::text'));
      expect(list, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(list, contains('AND employee_id=CAST(@employee AS uuid)'));
      expect(list, contains("'session_result_id': row[9]"));
      expect(list, contains("'details': await cipher.decrypt("));
      expect(list, isNot(contains('hr.can_access(CAST(@company AS uuid)')));
      expect(data, contains("'employee.read_sensitive')"));
    });

    test('the existing GET route still binds the requested employee and returns the list', () {
      final readRoute = section(
        request,
        "if (request.method == 'GET' && record == null) {",
        "if (request.method == 'POST' && record == null) {",
      );
      expect(readRoute, contains('training.list('));
      expect(readRoute, contains('company: company'));
      expect(readRoute, contains('employee: employee'));
      expect(readRoute, contains("'training': await training.list("));
    });

    test('database link stays nullable and company/employee scoped to approved results', () {
      final schema = section(
        migration,
        'ALTER TABLE hr.employee_training_record\n  ADD COLUMN session_result_id uuid,',
        'CREATE FUNCTION hr.guard_training_legacy_result_link()',
      );
      expect(schema, contains('ADD COLUMN session_result_id uuid,'));
      expect(schema, isNot(contains('session_result_id uuid NOT NULL')));
      expect(schema, contains('FOREIGN KEY(company_id,employee_id,session_result_id)'));
      expect(migration, contains("r.review_status='approved'"));
      expect(migration, contains('NEW.session_result_id IS NOT NULL'));
      expect(migration, contains('training_legacy_result_link_guard'));
    });
  });
}
