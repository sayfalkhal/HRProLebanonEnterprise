import 'dart:io';

import 'package:test/test.dart';

void main() {
  final configuration = File('lib/src/application/leave_balance_configuration.dart')
      .readAsStringSync();
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();
  final leaveData = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();
  final timeline = File('lib/src/data/schedule_timeline.dart').readAsStringSync();
  final attendanceRequest = File('lib/src/infrastructure/attendance_request.dart')
      .readAsStringSync();

  group('employee group rules source invariants (NOT RUN)', () {
    test('leave policy parses and validates same-company active groups', () {
      expect(configuration, contains("'employee_group'"));
      expect(leaveData, contains("'employee_group' =>"));
      expect(leaveData, contains('FROM hr.employee_group'));
      expect(leaveData, contains('archived_at IS NULL'));
    });

    test('leave resolution reads membership events as of each rule date', () {
      expect(engine, contains('FROM hr.employee_group_assignment'));
      expect(engine, contains('membership_active,effective_from::text'));
      expect(engine, contains("'employee_group' => context.memberOfGroup"));
      expect(engine, contains('bool? memberOfGroup(String groupId, String date)'));
      expect(engine, contains('event.effectiveFrom.compareTo(date) > 0'));
    });

    test('same-priority leave selectors collapse only calculation-identical outcomes', () {
      final outcomeEquality = engine.substring(
        engine.indexOf('bool _sameRuleOutcome('),
        engine.indexOf('Future<Map<String, bool?>> _contractEligibilityAsOf('),
      );
      for (final field in const [
        'left.amount == right.amount',
        'left.cadenceKind == right.cadenceKind',
        'left.basisKind == right.basisKind',
        'left.roundingMode == right.roundingMode',
        'left.carryoverMode == right.carryoverMode',
        'left.expiryMode == right.expiryMode',
        'left.balanceCapMode == right.balanceCapMode',
        'left.negativeBalanceMode == right.negativeBalanceMode',
      ]) {
        expect(outcomeEquality, contains(field));
      }
      expect(outcomeEquality, isNot(contains('eligibleServiceStates')));
      expect(outcomeEquality, isNot(contains('selectorKind')));
      expect(outcomeEquality, isNot(contains('selectorId')));
      expect(outcomeEquality, isNot(contains('priority')));
    });

    test('holiday group targets are validated and resolved by effective membership', () {
      expect(attendanceRequest, contains("request.uri.queryParameters['employee_group_id']"));
      expect(attendanceRequest, contains("body['employee_group_id']"));
      expect(attendance, contains('attendance_employee_group_is_active'));
      expect(attendance, contains("'employee_group_rule'"));
      expect(timeline, contains('FROM hr.employee_group_assignment'));
      expect(timeline, contains("'source_kind': 'employee_group'"));
      expect(timeline, contains("'employee_group_assignment_id': rule[11]"));
      expect(timeline, contains("'membership_effective_from': rule[12]"));
      expect(timeline, contains('attendance_has_hidden_group_holiday_rule'));
      expect(timeline, contains('if (outcomes.length > 1)'));
      expect(
        timeline,
        contains("sourceKind == 'employee_group' || matchingRules.length != 1"),
      );
    });

    test('closed holiday provenance retains every matching group source', () {
      expect(timeline, contains('src.employee_group_id::text'));
      expect(timeline, contains('src.employee_group_assignment_id::text'));
      expect(timeline, contains('src.membership_effective_from::text'));
      expect(timeline, contains("'employee_group_id': row[7]"));
      expect(timeline, contains("'employee_group_assignment_id': row[8]"));
      expect(timeline, contains("'membership_effective_from': row[9]"));
    });
  });
}
