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
  final migration = File(
    '../db/migrations/140_training_result_session_scope_lock.sql',
  ).readAsStringSync();
  final registrations = File('lib/src/data/training_registrations.dart')
      .readAsStringSync();
  final sessions = File('lib/src/data/training_sessions.dart')
      .readAsStringSync();

  group('F46 result/session scope lock source coverage (NOT RUN)', () {
    test('direct result review locks its session before checking branch scope', () {
      final review = section(
        migration,
        "IF NEW.review_status<>OLD.review_status THEN",
        '  ELSE\n    SELECT s.branch_id INTO session_branch',
      );
      final sessionRead = review.indexOf('FROM hr.training_session s');
      final sessionLock = review.indexOf('FOR SHARE');
      final permissionCheck = review.indexOf(
        "IF NOT hr.employee_has_access(OLD.company_id,OLD.employee_id,'employee.read_sensitive')",
      );

      expect(sessionRead, isNonNegative);
      expect(sessionLock, greaterThan(sessionRead));
      expect(permissionCheck, greaterThan(sessionLock));
      expect(
        review.indexOf("hr.can_access_branch(OLD.company_id,session_branch,'training.review')"),
        greaterThan(sessionLock),
      );
      expect(review, contains("hr.can_access_branch(OLD.company_id,session_branch,'training.review')"));
    });

    test('direct attendance and follow-up updates lock their session scope', () {
      final attendance = section(
        migration,
        '  ELSE\n    SELECT s.branch_id INTO session_branch',
        '  END IF;\n  RETURN NEW;',
      );
      final sessionRead = attendance.indexOf('FROM hr.training_session s');
      final sessionLock = attendance.indexOf('FOR SHARE');
      final permissionCheck = attendance.indexOf(
        "OR NOT hr.employee_has_access(OLD.company_id,OLD.employee_id,'employee.read_sensitive')",
      );

      expect(sessionRead, isNonNegative);
      expect(sessionLock, greaterThan(sessionRead));
      expect(permissionCheck, greaterThan(sessionLock));
      expect(
        attendance.indexOf("hr.can_access_branch(OLD.company_id,session_branch,'training.attendance')"),
        greaterThan(sessionLock),
      );
      expect(attendance, contains("hr.can_access_branch(OLD.company_id,session_branch,'training.attendance')"));
    });

    test('result scope and session branch changes use compatible row locks', () {
      final resultScope = section(
        File('lib/src/data/training_results.dart').readAsStringSync(),
        'Future<_ResultScope> _resultScope(',
        'Future<_SessionScope> _sessionScope(',
      );
      final sessionUpdate = section(
        sessions,
        'Future<Map<String, dynamic>> update({',
        'bool _validTransition(',
      );
      final branchLookup = resultScope.indexOf('FROM hr.training_session s');
      final sessionLock = sessionUpdate.indexOf('FOR UPDATE');

      expect(branchLookup, isNonNegative);
      expect(resultScope.substring(branchLookup), contains('FOR SHARE'));
      expect(sessionLock, isNonNegative);
    });

    test('registration lifecycle retains the registration-before-session order', () {
      final update = section(
        registrations,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      final registrationLock = update.indexOf(
        'SELECT status,version FROM hr.training_registration',
      );
      final sessionLock = update.indexOf(
        'await _lockSession(tx, company, session)',
      );

      expect(registrationLock, isNonNegative);
      expect(sessionLock, greaterThan(registrationLock));
      expect(update.substring(registrationLock, sessionLock), contains('FOR UPDATE'));
    });
  });
}
