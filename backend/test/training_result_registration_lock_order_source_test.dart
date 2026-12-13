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
  final results = File('lib/src/data/training_results.dart').readAsStringSync();
  final registrations = File('lib/src/data/training_registrations.dart')
      .readAsStringSync();
  final registrationGuard = File(
    '../db/migrations/130_training_registration_session_state.sql',
  ).readAsStringSync();
  final resultGuard = File(
    '../db/migrations/139_training_result_registration_lock.sql',
  ).readAsStringSync();

  group('F46 result-registration lock order source coverage (NOT RUN)', () {
    test('result creation locks registration before its parent session', () {
      final scope = section(
        results,
        'Future<_RegistrationScope> _registrationScope(',
        'Future<_ResultScope> _resultScope(',
      );
      final registrationLock = scope.indexOf(
        'FROM hr.training_registration',
      );
      final sessionLock = scope.indexOf(
        'FROM hr.training_session',
      );

      expect(registrationLock, isNonNegative);
      expect(sessionLock, greaterThan(registrationLock));
      expect(scope.substring(registrationLock, sessionLock), contains('FOR UPDATE'));
      expect(scope.substring(sessionLock), contains('FOR SHARE'));
      expect(scope, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(scope, contains('id=CAST(@registration AS uuid)'));
    });

    test('registration changes use the same registration-then-session order', () {
      final update = section(
        registrations,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      final registrationLock = update.indexOf(
        'SELECT status,version FROM hr.training_registration',
      );
      final sessionLock = update.indexOf('await _lockSession(tx, company, session)');

      expect(registrationLock, isNonNegative);
      expect(sessionLock, greaterThan(registrationLock));
      expect(update.substring(registrationLock, sessionLock), contains('FOR UPDATE'));
      expect(registrationGuard, contains('FROM hr.training_session s'));
      expect(registrationGuard, contains('FOR UPDATE'));
    });

    test('direct result inserts serialize registration state and session scope', () {
      final insertGuard = section(
        resultGuard,
        "IF TG_OP='INSERT' THEN",
        '  END IF;\n  NEW.last_changed_by',
      );
      final registrationLock = insertGuard.indexOf('FROM hr.training_registration r');
      final sessionLock = insertGuard.indexOf('FROM hr.training_session s');

      expect(registrationLock, isNonNegative);
      expect(sessionLock, greaterThan(registrationLock));
      expect(insertGuard.substring(registrationLock, sessionLock), contains('FOR UPDATE'));
      expect(
        insertGuard.substring(registrationLock, sessionLock),
        contains('IF NOT FOUND THEN'),
      );
      expect(
        insertGuard.substring(registrationLock, sessionLock),
        contains("USING ERRCODE='42501'"),
      );
      expect(insertGuard.substring(sessionLock), contains('FOR SHARE'));
      expect(insertGuard, contains("registration_status NOT IN ('registered','confirmed')"));
      expect(insertGuard, contains("'employee.read_sensitive'"));
      expect(insertGuard, contains("'training.attendance'"));
    });
  });
}
