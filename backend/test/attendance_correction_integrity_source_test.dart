// OWNER-CONFIRMED / RUNTIME UNVERIFIED
// Source contract for the attendance correction integrity policy.
import 'dart:io';

import 'package:test/test.dart';

String _compact(String source) => source.replaceAll(RegExp(r'\s+'), ' ');

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  final endAt = source.indexOf(end, startAt + start.length);
  if (startAt < 0 || endAt < 0) {
    fail('Could not find source section: $start .. $end');
  }
  return _compact(source.substring(startAt, endAt));
}

void main() {
  final attendanceSource = File('lib/src/data/attendance.dart').readAsStringSync();
  final requestSource = File(
    'lib/src/infrastructure/attendance_request.dart',
  ).readAsStringSync();
  final policySource = File(
    'lib/src/application/attendance_correction_policy.dart',
  ).readAsStringSync();
  final attendance = _compact(attendanceSource);
  final request = _compact(requestSource);
  final policy = _compact(policySource);

  group('attendance correction integrity source policy', () {
    test('exposes a reusable request and decision validation contract', () {
      expect(policy, contains('enum AttendanceCorrectionRejection'));
      for (final rejection in [
        'emptyReason',
        'invalidDirection',
        'closedPeriod',
        'pendingCorrectionExists',
        'selfApproval',
        'alreadyDecided',
        'invalidDecision',
      ]) {
        expect(policy, contains(rejection));
      }
      expect(policy, contains('final class AttendanceCorrectionPolicy'));
      expect(policy, contains('validateRequest({'));
      expect(policy, contains('validateDecision({'));
      expect(policy, contains('allRelevantPeriodsOpen'));
      expect(policy, contains('requesterId'));
      expect(policy, contains('actorId'));
      expect(policy, contains('alreadyDecided'));
      for (final direction in [
        'in',
        'out',
        'break_start',
        'break_end',
        'unknown',
      ]) {
        expect(policy, contains("'$direction'"));
      }

      final validateRequest = _section(
        policy,
        'validateRequest({',
        'validateDecision({',
      );
      expect(validateRequest, contains('reason'));
      expect(validateRequest, contains('proposedDirection'));
      expect(validateRequest, contains('allRelevantPeriodsOpen'));
      expect(validateRequest, contains('hasPendingCorrection'));
      expect(validateRequest, contains('AttendanceCorrectionRejection.emptyReason'));
      expect(
        validateRequest,
        contains('AttendanceCorrectionRejection.invalidDirection'),
      );
      expect(
        validateRequest,
        contains('AttendanceCorrectionRejection.closedPeriod'),
      );
      expect(
        validateRequest,
        contains('AttendanceCorrectionRejection.pendingCorrectionExists'),
      );
      expect(validateRequest, contains('if (hasPendingCorrection)'));
      expect(
        validateRequest,
        contains('return AttendanceCorrectionRejection.pendingCorrectionExists'),
      );

      final validateDecision = _section(
        policy,
        'validateDecision({',
        'effectiveValue({',
      );
      expect(validateDecision, contains('requesterId'));
      expect(validateDecision, contains('actorId'));
      expect(validateDecision, contains('decision'));
      expect(validateDecision, contains('reason'));
      expect(validateDecision, contains('alreadyDecided'));
      expect(validateDecision, contains('allRelevantPeriodsOpen'));
      expect(
        validateDecision,
        contains('AttendanceCorrectionRejection.emptyReason'),
      );
      expect(
        validateDecision,
        contains('AttendanceCorrectionRejection.invalidDecision'),
      );
      expect(
        validateDecision,
        contains('AttendanceCorrectionRejection.selfApproval'),
      );
      expect(
        validateDecision,
        contains('AttendanceCorrectionRejection.alreadyDecided'),
      );
      expect(
        validateDecision,
        contains('AttendanceCorrectionRejection.closedPeriod'),
      );
    });

    test('effective value preserves original punch except after approval', () {
      expect(policy, contains('final class AttendanceCorrectionPunchValue'));
      expect(policy, contains('final DateTime occurredAt'));
      expect(policy, contains('final String direction'));
      expect(policy, contains('effectiveValue({'));
      expect(policy, contains("status == 'approved'"));
      expect(policy, contains('AttendanceCorrectionPunchValue original'));
      expect(policy, contains('AttendanceCorrectionPunchValue proposed'));
      expect(policy, contains(': original'));
      expect(policy, contains("'pending'"));
      expect(policy, contains("'rejected'"));
      expect(policy, contains('ArgumentError'));
    });

    test('requires a nonempty request reason at the HTTP boundary', () {
      expect(
        request,
        contains("reason: _text(body['reason'], 1000, required: true)"),
      );
      expect(
        request,
        contains("!{'approved', 'rejected'}.contains(decision)"),
      );
      expect(request, contains("'Invalid correction decision'"));
      final decisionRoute = _section(
        request,
        "segments[2] == 'decision'",
        "segments[0] == 'periods'",
      );
      expect(
        decisionRoute,
        contains("reason: _text(body['reason'], 1000, required: true)"),
      );
    });

    test('requests are scoped, audited, and stored as encrypted proposals', () {
      final method = _section(
        attendance,
        'Future<Map<String, dynamic>> requestCorrection({',
        'Future<Map<String, dynamic>> decideCorrection({',
      );
      expect(method, contains("permission: 'employee.manage'"));
      expect(
        method,
        contains(
          "scopePermissions: const ['employee.manage', 'employee.read_sensitive']",
        ),
      );
      expect(method, contains('resolveScopeBranches: (tx) => _resolvePunchScope'));
      expect(method, contains('requireActiveBranches: true'));
      expect(method, contains('await lockAttendanceCompany(tx, company)'));
      expect(method, contains('await _requireOpenPeriodsForBranches('));
      expect(
        method,
        contains('[rows.single[0] as DateTime, oldAt, proposedAt]'),
      );
      expect(method, contains('cipher.encrypt('));
      expect(method, contains(r"employee: 'attendance-correction:$id'"));
      expect(method, contains('INSERT INTO hr.attendance_correction('));
      expect(method, contains('reason_ciphertext,requested_by'));
      expect(method, contains("'attendance.correction_requested'"));
      expect(method, isNot(contains('UPDATE hr.attendance_punch')));
    });

    test('only one undecided request may exist for a punch', () {
      final method = _section(
        attendance,
        'Future<Map<String, dynamic>> requestCorrection({',
        'Future<Map<String, dynamic>> decideCorrection({',
      );
      expect(method, contains('final openCorrection = await tx.execute('));
      expect(method, contains('LEFT JOIN hr.attendance_correction_decision d'));
      expect(method, contains('AND d.id IS NULL'));
      expect(method, contains('if (openCorrection.single[0] == true)'));
      expect(method, contains('throw const OperationConflict()'));
    });

    test('decisions prevent self-approval and duplicate decisions', () {
      final method = _section(
        attendance,
        'Future<Map<String, dynamic>> decideCorrection({',
        'Future<List<Map<String, dynamic>>> periods({',
      );
      expect(method, contains('rows.single[0] == actor'));
      expect(method, contains('throw const OperationDenied()'));
      expect(method, contains('FROM hr.attendance_correction_decision'));
      expect(method, contains('if (existing.isNotEmpty)'));
      expect(method, contains('throw const OperationConflict()'));
      expect(method, contains('await _requireOpenPeriodsForBranches('));
      expect(
        method,
        contains('[originalAt, currentAt, rows.single[1] as DateTime]'),
      );
    });

    test('decision outcomes are appended and their reasons stay encrypted', () {
      final method = _section(
        attendance,
        'Future<Map<String, dynamic>> decideCorrection({',
        'Future<List<Map<String, dynamic>>> periods({',
      );
      expect(method, contains('INSERT INTO hr.attendance_correction_decision('));
      expect(method, contains('decision,decided_by,reason_ciphertext'));
      expect(
        method,
        contains(r"employee: 'attendance-correction-decision:$correction'"),
      );
      expect(method, contains("'attendance.correction_decided'"));
      expect(method, isNot(contains('UPDATE hr.attendance_correction')));
      expect(method, isNot(contains('DELETE FROM hr.attendance_correction')));
      expect(method, isNot(contains('UPDATE hr.attendance_correction_decision')));
      expect(method, isNot(contains('DELETE FROM hr.attendance_correction_decision')));
    });

    test('listing decrypts reasons with company and correction-specific scope', () {
      final method = _section(
        attendance,
        'Future<Map<String, dynamic>> corrections({',
        'Future<Map<String, dynamic>> requestCorrection({',
      );
      expect(method, contains('company: company'));
      expect(method, contains(r"employee: 'attendance-correction:$id'"));
      expect(
        method,
        contains(r"employee: 'attendance-correction-decision:$id'"),
      );
      expect(method, contains("'can_decide': row[15] == true && row[5] != actor"));
    });
  });
}
