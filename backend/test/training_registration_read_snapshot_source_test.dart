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
  final registrations = File('lib/src/data/training_registrations.dart')
      .readAsStringSync();
  final sessions = File('lib/src/data/training_sessions.dart').readAsStringSync();
  final results = File('lib/src/data/training_results.dart')
      .readAsStringSync();

  group('F46 registration read snapshot source coverage (NOT RUN)', () {
    test('session branch is locked before roster rows and capabilities are read', () {
      final list = section(
        registrations,
        'Future<Map<String, dynamic>> list({',
        'Future<Map<String, dynamic>> create({',
      );
      final sessionSelect = list.indexOf('SELECT branch_id::text FROM hr.training_session');
      final registrationSelect = list.indexOf('SELECT id::text,session_id::text,employee_id::text');
      final capabilities = list.indexOf("await _capabilities(tx, company, branch)");

      expect(sessionSelect, isNonNegative);
      expect(registrationSelect, greaterThan(sessionSelect));
      expect(capabilities, greaterThan(registrationSelect));
      expect(list.substring(sessionSelect, registrationSelect), contains('FOR SHARE'));
      expect(list, contains('WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)'));
      expect(list, contains('AND session_id=CAST(@session AS uuid)'));
    });

    test('result list follows the same parent-session lock-before-permission pattern', () {
      final list = section(
        results,
        'Future<Map<String, dynamic>> list({',
        'Future<Map<String, dynamic>> create({',
      );
      final scope = list.indexOf('final scope = await _sessionScope(tx, company, session)');
      final permission = list.indexOf('await _requireAnySessionPermission');
      final rows = list.indexOf('final rows = await tx.execute(');

      expect(scope, isNonNegative);
      expect(permission, greaterThan(scope));
      expect(rows, greaterThan(permission));
      expect(results, contains('SELECT branch_id::text FROM hr.training_session'));
      expect(section(
        results,
        'Future<_SessionScope> _sessionScope(',
        'Future<bool> _hasSessionPermission(',
      ), contains('FOR SHARE'));
    });

    test('branch-changing session update holds the conflicting parent lock', () {
      final update = section(
        sessions,
        'Future<Map<String, dynamic>> update({',
        'bool _validTransition(',
      );
      final lock = update.indexOf('SELECT status,capacity,version FROM hr.training_session');
      final write = update.indexOf('UPDATE hr.training_session SET');

      expect(lock, isNonNegative);
      expect(write, greaterThan(lock));
      expect(update.substring(lock, write), contains('FOR UPDATE'));
      expect(update, contains('WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)'));
    });
  });
}
