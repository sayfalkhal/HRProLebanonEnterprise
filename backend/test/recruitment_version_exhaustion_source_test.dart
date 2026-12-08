import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source section: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  return source.substring(startAt, endAt < 0 ? source.length : endAt);
}

void _expectBefore(String source, String guard, String mutation) {
  final guardAt = source.indexOf(guard);
  final mutationAt = source.indexOf(mutation);
  expect(guardAt, greaterThanOrEqualTo(0), reason: 'Missing guard: $guard');
  expect(mutationAt, greaterThan(guardAt),
      reason: 'Expected $guard before $mutation');
}

void main() {
  final staffing = File('lib/src/data/staffing_plans.dart').readAsStringSync();
  final recruitment =
      File('lib/src/data/recruitment_requests.dart').readAsStringSync();
  final staffingRoute =
      File('lib/src/infrastructure/staffing_plan_request.dart').readAsStringSync();
  final recruitmentRoute =
      File('lib/src/infrastructure/recruitment_request.dart').readAsStringSync();

  group('F08/F09 version exhaustion source contract (NOT RUN)', () {
    test('F08 guards each plan mutation and line update before its write', () {
      expect(staffing, contains('static const _maxVersion = 2147483647;'));

      final period = _section(
        staffing,
        '  Future<Map<String, dynamic>> changePeriod(',
        '  Future<Map<String, dynamic>> createLine(',
      );
      _expectBefore(period, '_requireDraftVersion(current, version);',
          'UPDATE hr.staffing_plan');
      _expectBefore(period, '_requireDraftVersion(current, version);', 'await _audit(');

      final createLine = _section(
        staffing,
        '  Future<Map<String, dynamic>> createLine(',
        '  Future<Map<String, dynamic>> changeLine(',
      );
      _expectBefore(createLine, '_requireDraftVersion(current, version);',
          'INSERT INTO hr.staffing_plan_line');
      _expectBefore(createLine, '_requireDraftVersion(current, version);',
          'await _advancePlan(');
      _expectBefore(createLine, '_requireDraftVersion(current, version);',
          'await _audit(');

      final changeLine = _section(
        staffing,
        '  Future<Map<String, dynamic>> changeLine(',
        '  Future<Map<String, dynamic>> archive(',
      );
      _expectBefore(changeLine, '_requireDraftVersion(current, version);',
          'UPDATE hr.staffing_plan_line');
      _expectBefore(changeLine, '(previous.single[1] as int) >= _maxVersion',
          'UPDATE hr.staffing_plan_line');
      _expectBefore(changeLine, '_requireDraftVersion(current, version);',
          'await _advancePlan(');
      _expectBefore(changeLine, '(previous.single[1] as int) >= _maxVersion',
          'await _advancePlan(');
      expect(changeLine.indexOf('UPDATE hr.staffing_plan_line'),
          lessThan(changeLine.indexOf('await _advancePlan(')));
      expect(changeLine.indexOf('await _advancePlan('),
          lessThan(changeLine.indexOf("action: 'staffing_plan.line_changed'")));

      final archive = _section(
        staffing,
        '  Future<Map<String, dynamic>> archive(',
        '  Future<Map<String, dynamic>> _detail(',
      );
      _expectBefore(archive, '_requireDraftVersion(current, version);',
          'UPDATE hr.staffing_plan');
      _expectBefore(archive, '_requireDraftVersion(current, version);', 'await _audit(');

      final advancePlan = _section(
        staffing,
        '  Future<int> _advancePlan(',
        '  Future<bool> _companyAccess(',
      );
      _expectBefore(advancePlan, 'version=version+1', 'RETURNING version');
      final draftGuard = _section(
        staffing,
        '  int _requireDraftVersion(',
        '  Future<int> _advancePlan(',
      );
      expect(draftGuard, contains('current.version >= _maxVersion'));
      expect(draftGuard, contains('throw const OperationConflict();'));
    });

    test('F09 guards every versioned workflow path before writes and events', () {
      expect(recruitment, contains('static const _maxVersion = 2147483647;'));

      final updateDraft = _section(
        recruitment,
        '  Future<Map<String, dynamic>> updateDraft(',
        '  Future<Map<String, dynamic>> submit(',
      );
      _expectBefore(updateDraft, 'version >= _maxVersion',
          'UPDATE hr.recruitment_request');
      _expectBefore(updateDraft, 'version >= _maxVersion', 'await _event(');

      final submit = _section(
        recruitment,
        '  Future<Map<String, dynamic>> submit(',
        '  Future<Map<String, dynamic>> decide(',
      );
      _expectBefore(submit, 'version >= _maxVersion',
          'INSERT INTO hr.recruitment_approval_step');
      _expectBefore(submit, 'version >= _maxVersion',
          'UPDATE hr.recruitment_request');
      _expectBefore(submit, 'version >= _maxVersion', 'await _event(');

      final decide = _section(
        recruitment,
        '  Future<Map<String, dynamic>> decide(',
        '  Future<Map<String, dynamic>> closeOrCancel(',
      );
      _expectBefore(decide, 'version >= _maxVersion',
          'UPDATE hr.recruitment_approval_step');
      _expectBefore(decide, 'version >= _maxVersion',
          'UPDATE hr.recruitment_request');
      _expectBefore(decide, 'version >= _maxVersion', 'await _event(');

      final closeOrCancel = _section(
        recruitment,
        '  Future<Map<String, dynamic>> closeOrCancel(',
        '  Future<Map<String, dynamic>> getApprovalPolicy(',
      );
      _expectBefore(closeOrCancel, 'version >= _maxVersion',
          'UPDATE hr.recruitment_request');
      _expectBefore(closeOrCancel, 'version >= _maxVersion', 'await _event(');

      final setPolicy = _section(
        recruitment,
        '  Future<Map<String, dynamic>> setApprovalPolicy(',
        '  Future<Map<String, dynamic>>',
      );
      _expectBefore(setPolicy, 'actual >= _maxVersion',
          'INSERT INTO hr.recruitment_approval_policy');
      _expectBefore(setPolicy, 'actual >= _maxVersion',
          'UPDATE hr.recruitment_approval_policy');
      _expectBefore(setPolicy, 'actual >= _maxVersion',
          'DELETE FROM hr.recruitment_approval_level');
      _expectBefore(setPolicy, 'actual >= _maxVersion',
          'INSERT INTO hr.recruitment_approval_level');
      _expectBefore(setPolicy, 'actual >= _maxVersion',
          'INSERT INTO hr.recruitment_approval_policy_event');
    });

    test('both APIs map version conflicts to HTTP 409', () {
      expect(staffingRoute, contains('on OperationConflict'));
      expect(staffingRoute, contains("409, {'error': 'staffing_plan_conflict'}"));
      expect(recruitmentRoute, contains('on OperationConflict'));
      expect(recruitmentRoute,
          contains("409, {'error': 'recruitment_request_conflict'}"));
    });
  });
}
