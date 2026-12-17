import 'dart:io';

import 'package:test/test.dart';

String _method(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, greaterThanOrEqualTo(0), reason: 'Missing source method: $signature');
  final next = source.indexOf('\n  Future<', start + signature.length);
  return source.substring(start, next < 0 ? source.length : next);
}

void main() {
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();
  final companyLock = File(
    'lib/src/data/attendance_company_lock.dart',
  ).readAsStringSync();

  group('attendance period integrity source', () {
    test('enforces period lifecycle and prevents self approval', () {
      final change = _method(
        attendance,
        '  Future<Map<String, dynamic>> changePeriod({',
      );
      expect(change, contains("'submitted' => status == 'open' || status == 'reopened'"));
      expect(
        change,
        contains("'approved' ||\n        'rejected' => status == 'submitted' && previousActor != actor"),
      );
      expect(change, contains("'closed' => status == 'approved'"));
      expect(change, contains("'reopened' => status == 'closed' || status == 'rejected'"));
      expect(change, contains('if (!valid) throw const OperationConflict();'));

      final periods = _method(
        attendance,
        '  Future<List<Map<String, dynamic>>> periods({',
      );
      expect(periods, contains("row[3] == 'submitted'"));
      expect(periods, contains('row[4] != actor'));
    });

    test('reopening requires its own permission and a nonblank reason', () {
      final change = _method(
        attendance,
        '  Future<Map<String, dynamic>> changePeriod({',
      );
      final normalized = change.replaceAll(RegExp(r'\s+'), ' ');
      expect(
        normalized,
        contains("permission: event == 'reopened' ? 'attendance.period.reopen' : 'employee.manage'"),
      );
      expect(
        normalized,
        contains("if (event == 'reopened' && reason.trim().isEmpty)"),
      );
      expect(change, contains('throw const OperationConflict();'));
      expect(change, contains("'reason': reason.trim()"));
    });

    test('closed periods protect movements, corrections, and overtime under a shared lock', () {
      expect(companyLock, contains('pg_advisory_xact_lock('));
      expect(companyLock, contains('hashtextextended(CAST(@company AS text),0)'));

      final protectedMethods = <String>[
        '  Future<Map<String, dynamic>> recordManual({',
        '  Future<Map<String, dynamic>> importBatch({',
        '  Future<Map<String, dynamic>> importDeviceBatch({',
        '  Future<Map<String, dynamic>> requestCorrection({',
        '  Future<Map<String, dynamic>> decideCorrection({',
        '  Future<Map<String, dynamic>> requestOvertime({',
        '  Future<Map<String, dynamic>> decideOvertime({',
      ];
      for (final signature in protectedMethods) {
        final body = _method(attendance, signature);
        expect(body, contains('await lockAttendanceCompany(tx, company);'), reason: signature);
        expect(body, contains('_requireOpenPeriod'), reason: signature);
      }

      final assign = _method(
        attendance,
        '  Future<Map<String, dynamic>> assignUnmapped({',
      );
      expect(assign, contains('_resolvePunchAssignmentScope(tx, company, punch, employee)'));
      expect(assign, contains('assignmentBranches'));
      expect(assign, contains('SELECT occurred_at FROM hr.attendance_punch'));
      expect(assign, contains('punchRows.single[0] as DateTime'));
      expect(assign, contains('await _requireOpenPeriodForBranches('));
      expect(
        assign.indexOf('await _requireOpenPeriodForBranches('),
        lessThan(assign.indexOf('INSERT INTO hr.attendance_punch_assignment(')),
        reason: 'assignment must check the period before inserting the assignment',
      );

      final periodChanges = _method(
        attendance,
        '  Future<Map<String, dynamic>> changePeriod({',
      );
      expect(periodChanges, contains('await lockAttendanceCompany(tx, company);'));
    });

    test('pending corrections or overtime prevent period closure', () {
      final change = _method(
        attendance,
        '  Future<Map<String, dynamic>> changePeriod({',
      );
      final closeValidation = change.substring(change.indexOf("if (event == 'closed')"));
      expect(closeValidation, contains('hr.attendance_correction c'));
      expect(closeValidation, contains('hr.attendance_correction_decision d'));
      expect(closeValidation, contains('hr.attendance_overtime_request r'));
      expect(closeValidation, contains('hr.attendance_overtime_decision d'));
      expect(closeValidation, contains('d.id IS NULL'));
      expect(closeValidation, contains('if (pending.single[0] == true) throw const OperationConflict();'));
    });

    test('period history, audit, and T021 holiday snapshots remain append only', () {
      final change = _method(
        attendance,
        '  Future<Map<String, dynamic>> changePeriod({',
      );
      final normalized = change.replaceAll(RegExp(r'\s+'), ' ');
      expect(normalized, contains('ORDER BY id FOR UPDATE'));
      expect(change, contains('INSERT INTO hr.attendance_period_event('));
      expect(change, contains("'attendance.period_event'"));
      expect(change, contains("'snapshot_version': event == 'closed' ? 1 : null"));
      expect(change, contains('INSERT INTO hr.attendance_period_holiday_snapshot('));
      expect(change, contains('INSERT INTO hr.attendance_period_holiday_snapshot_rule_source('));
      expect(change, contains('employee_group_id'));
      expect(change, contains('employee_group_assignment_id'));
      expect(change, contains('membership_effective_from'));
      expect(change, contains('rule_effective_from'));

      // Period events and snapshots are recorded as new rows; state is derived
      // from the latest event rather than overwriting the previous decision.
      expect(change, isNot(contains('UPDATE hr.attendance_period_event')));
      expect(change, isNot(contains('DELETE FROM hr.attendance_period_event')));
      expect(change, isNot(contains('UPDATE hr.attendance_period_holiday_snapshot')));
      expect(change, isNot(contains('DELETE FROM hr.attendance_period_holiday_snapshot')));
    });
  });
}
