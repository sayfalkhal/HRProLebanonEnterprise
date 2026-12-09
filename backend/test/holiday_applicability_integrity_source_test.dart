import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String startMarker, String endMarker) {
  final start = source.indexOf(startMarker);
  expect(start, greaterThanOrEqualTo(0), reason: 'Missing source marker: $startMarker');
  final end = source.indexOf(endMarker, start + startMarker.length);
  expect(end, greaterThan(start), reason: 'Missing section boundary: $endMarker');
  return source.substring(start, end);
}

void main() {
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();
  final timeline = File('lib/src/data/schedule_timeline.dart').readAsStringSync();

  group('holiday applicability integrity source', () {
    test('requires one supported scope and a valid outcome and reason', () {
      final createRule = _section(
        attendance,
        '  Future<Map<String, dynamic>> createHolidayApplicabilityRule({',
        '  Future<Map<String, dynamic>> list({',
      );
      expect(createRule, contains('[branch, employee, employmentType, employeeGroup]'));
      expect(createRule, contains('.length !=\n        1'));
      expect(createRule, contains("!{'applicable', 'not_applicable'}.contains(applicability)"));
      expect(createRule, contains('reason.trim().isEmpty'));
      expect(createRule, contains("'employment_type': employmentType"));
      expect(createRule, contains("'employee_group': employeeGroup"));
      expect(createRule, contains('requireActiveBranches: true'));

      // The T039 storage contract has no contract scope. Keep the supported
      // selector list explicit so a future schema addition needs an intentional
      // contract resolution and integrity path before it is considered covered.
      expect(createRule, isNot(contains('employmentContract')));
      expect(createRule, isNot(contains('contract_id')));
    });

    test('rejects future effective dates and rules for archived or closed periods', () {
      final createRule = _section(
        attendance,
        '  Future<Map<String, dynamic>> createHolidayApplicabilityRule({',
        '  Future<Map<String, dynamic>> list({',
      );
      final normalized = createRule.replaceAll(RegExp(r'\s+'), ' ');
      expect(normalized, contains('AND archived_at IS NULL FOR UPDATE'));
      expect(createRule, contains('if (effectiveFrom.compareTo(holidayDate) > 0)'));
      expect(createRule, contains("'Effective date cannot follow the holiday date'"));
      expect(createRule, contains('await _requireOpenPeriodForBranches('));
      expect(createRule, contains('requireActiveBranches: true'));
      expect(normalized, contains('effectiveFrom.compareTo(holidayDate) > 0'));
      expect(createRule, contains('AND id=CAST(@employee AS uuid) AND archived_at IS NULL'));
      expect(createRule, contains('FOR SHARE'));
      expect(createRule, contains('hr.employment_type'));
      expect(createRule, contains('hr.attendance_employee_group_is_active'));
    });

    test('loads only company-owned rules effective on the holiday date', () {
      final resolver = _section(
        timeline,
        'readScheduleHolidaysByEmployee(',
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
      );
      expect(resolver, contains('WHERE e.company_id=CAST(@company AS uuid)'));
      expect(resolver, contains('WHERE r.company_id=CAST(@company AS uuid)'));
      expect(resolver, contains('h.holiday_on BETWEEN CAST(@from AS date) AND CAST(@to AS date)'));
      expect(resolver, contains('r.effective_from<=h.holiday_on'));
      expect(resolver, contains('ORDER BY r.holiday_id,r.effective_from DESC,r.created_at DESC,r.id DESC'));
      expect(resolver, contains('AND effective_from<=CAST(@to AS date)'));
      expect(resolver, contains('AND effective_from<=CAST(@to AS date)'));
      expect(resolver, contains("(event[4] as String).compareTo(date) > 0"));
      expect(resolver, contains('assignment![3].compareTo(date) <= 0'));
    });

    test('resolves branch, direct employee, employment type, and active group scopes', () {
      final resolver = _section(
        timeline,
        'readScheduleHolidaysByEmployee(',
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
      );
      expect(resolver, contains('(rule) => rule![3] == employee'));
      expect(resolver, contains('(rule) => rule![2] == branch'));
      expect(resolver, contains('(rule) => rule![4] == employmentTypeId'));
      expect(resolver, contains(".where((event) => event[3] == true)"));
      expect(resolver, contains('(rule) => rule![5] == membership[2]'));
      expect(resolver, contains("'source_kind': 'branch'"));
      expect(resolver, contains("'source_kind': 'employee'"));
      expect(resolver, contains("'source_kind': 'employment_type'"));
      expect(resolver, contains("'source_kind': 'employee_group'"));
      expect(resolver, contains("'applicability_source'] = 'company'"));
    });

    test('rejects conflicting scope outcomes and missing type assignment coverage', () {
      final resolver = _section(
        timeline,
        'readScheduleHolidaysByEmployee(',
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
      );
      expect(resolver, contains('if (outcomes.length > 1) {'));
      expect(resolver, contains('throw const OperationConflict();'));
      expect(resolver, contains('final matchingRules = <List<dynamic>>['));
      final matchingRuleResolution = _section(
        resolver,
        'final matchingRules =',
        'final outcomes =',
      );
      expect(matchingRuleResolution, contains('if (directRule != null) directRule'));
      expect(resolver, contains('if (branchRule != null) branchRule'));
      expect(resolver, contains('if (employmentTypeRule != null) employmentTypeRule'));
      expect(resolver, contains('...groupRules'));
      final outcomeResolution = _section(
        resolver,
        'final outcomes =',
        'if (outcomes.length > 1)',
      );
      expect(outcomeResolution, contains('matchingRules.map((rule) => rule[7]).toSet()'));
      expect(resolver, contains('final hasAnyEffectiveTypeRule = rules.any('));
      expect(resolver, contains('if (employmentTypeId == null && hasAnyEffectiveTypeRule)'));
      final resolutionAuthority = _section(
        resolver,
        'final resolutionRules =',
        'final hasLaterBranchMutation =',
      );
      expect(resolutionAuthority, contains('directRule == null'));
      expect(resolutionAuthority, contains(': <List<dynamic>>[directRule]'));
      final provenance = _section(
        resolver,
        'for (final rule in resolutionRules)',
        'final onlyGroup = resolutionRules.every',
      );
      expect(provenance, contains("'rule_id': rule[0]"));
      expect(provenance, contains("? 'employee'"));
      expect(resolver, contains('resolutionRules.single[0]'));
      expect(resolver, contains("'applicability_rule_sources'] = sources"));
    });

    test('fails closed on hidden rules and unreviewed public dates', () {
      final resolver = _section(
        timeline,
        'readScheduleHolidaysByEmployee(',
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
      );
      expect(resolver, contains('hr.attendance_has_hidden_type_holiday_rule'));
      expect(resolver, contains('hr.attendance_has_hidden_group_holiday_rule'));
      expect(resolver, contains('if (hiddenTypeRule.single[0] == true)'));
      expect(resolver, contains('if (hiddenGroupRule.single[0] == true)'));
      expect(resolver, contains('throw const OperationDenied();'));
      expect(resolver, contains("if (baseStatus != 'review_required')"));
      expect(resolver, contains("'review_required'"));
    });

    test('archived holidays stop at archive date and closed history uses validated snapshots', () {
      final companyHolidayRead = _section(
        timeline,
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
        '\n}',
      );
      expect(companyHolidayRead, contains('h.archived_at IS NULL OR h.holiday_on <='));
      expect(companyHolidayRead, contains("AT TIME ZONE 'Asia/Beirut'"));

      final resolver = _section(
        timeline,
        'readScheduleHolidaysByEmployee(',
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
      );
      expect(resolver, contains("if (row[3] != 'closed') continue;"));
      expect(resolver, contains("if (closedEvent != null && closedEvent['snapshot_version'] == 1)"));
      expect(resolver, contains("snapshotSet['complete'] != true"));
      expect(resolver, contains('throw const OperationConflict();'));
      expect(resolver, contains('if (snapshot == null) throw const OperationConflict();'));
      final normalized = resolver.replaceAll(RegExp(r'\s+'), ' ');
      expect(normalized, contains('expected_row_count=( SELECT count(*) FROM hr.attendance_period_holiday_snapshot s'));
      expect(resolver, contains('expected_holiday_ids'));
      expect(resolver, contains('expected_rule_source_count'));
      expect(resolver, contains('if (sources.length != expectedSources ||'));
      expect(resolver, contains('sourceKinds.difference('));
      expect(resolver, contains("} else if (closedEvent == null) {"));
      expect(resolver, contains('// Existing closed periods predate F26 snapshots'));
      expect(resolver, contains("'applicability_source'] = 'company'"));
    });

    test('branch history and group/type snapshots prevent later-state leakage', () {
      final resolver = _section(
        timeline,
        'readScheduleHolidaysByEmployee(',
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
      );
      expect(resolver, contains('employee_group_assignment_id'));
      expect(resolver, contains('membership_effective_from'));
      expect(resolver, contains('employment_type_assignment_id_at_close'));
      expect(resolver, contains('employment_type_effective_from_at_close'));
      expect(resolver, contains('branch_id_at_close'));
      expect(resolver, contains('hr.employee_history h'));
      expect(resolver, contains("'branch_id'=ANY(h.changed_fields)"));
      expect(resolver, contains('hr.attendance_holiday_branch_rule_may_apply'));
      expect(resolver, contains('if (mayApply.single[0] == true)'));
      expect(resolver, contains("'employee_group_memberships_at_close'"));
      expect(resolver, contains("'employee_group_memberships_as_of'"));
    });
  });
}
