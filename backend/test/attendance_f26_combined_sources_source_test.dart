import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final timeline = File('lib/src/data/schedule_timeline.dart').readAsStringSync();
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();
  final migration =
      File('../db/migrations/138_f26_holiday_snapshot_sources.sql')
          .readAsStringSync();
  final grants = File('../deploy/host/grant-runtime-role.sql').readAsStringSync();

  final resolver = _section(
    timeline,
    'readScheduleHolidaysByEmployee(\n  Session tx,',
    'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
  );
  final closeSnapshot = _section(
    attendance,
    'Future<Map<String, dynamic>> changePeriod({',
    'Future<Map<String, dynamic>> recordManual({',
  );
  final sourceReadValidation = _section(
    timeline,
    'final ruleSourcesByKey = <String, List<Map<String, dynamic>>>{};',
    'final snapshotByKey = {',
  );

  group('F26 combined holiday snapshot source invariants (NOT RUN)', () {
    test('equal branch and employment-type rules retain both sources', () {
      final combined = _section(
        resolver,
        "if (branchRule != null && employmentTypeRule != null) {",
        "} else if (branchRule != null) {",
      );
      expect(
        resolver,
        contains('branchRule[6] != employmentTypeRule[6]'),
      );
      expect(combined, contains("..['applicability_status'] = branchRule[6]"));
      expect(combined, contains("..['applicability_source'] = 'combined'"));
      expect(combined, contains("..['applicability_rule_id'] = null"));
      expect(combined, contains("..['applicability_effective_from'] = null"));
      expect(combined, contains("'source_kind': 'branch'"));
      expect(combined, contains("'source_kind': 'employment_type'"));
      expect(combined, contains("'applicability': branchRule[6]"));
      expect(combined, contains("'applicability': employmentTypeRule[6]"));
    });

    test('direct employee rule still precedes scoped branch/type combination', () {
      final employeeResolution = _section(
        resolver,
        'if (directRule != null && baseStatus != \'review_required\') {',
        'if (branchRule != null && employmentTypeRule != null &&',
      );
      expect(employeeResolution, contains("..['applicability_source'] = 'employee'"));
      expect(employeeResolution, contains("'source_kind': 'employee'"));
      expect(employeeResolution, isNot(contains("'source_kind': 'combined'")));
    });

    test('company, single-rule, and combined snapshots store source counts 0, 1, and 2', () {
      expect(resolver, contains("..['applicability_source'] = 'company'"));
      expect(resolver, contains("..['applicability_rule_sources'] = const []"));
      expect(resolver, contains("'source_kind': 'branch'"));
      expect(resolver, contains("'source_kind': 'employee'"));
      expect(resolver, contains("'source_kind': 'employment_type'"));
      expect(resolver, contains("'source_kind': 'branch'"));
      expect(closeSnapshot, contains("(holidayValue['applicability_rule_sources'] as List?)?.length ?? 0"));
      expect(closeSnapshot, contains('expected_rule_source_count'));
      expect(closeSnapshot, contains('for (final source in ruleSources)'));
      expect(
        closeSnapshot,
        contains('INSERT INTO hr.attendance_period_holiday_snapshot_rule_source('),
      );
    });

    test('close writes parent snapshot and provenance rows in the close transaction', () {
      final eventInsert = closeSnapshot.indexOf('INSERT INTO hr.attendance_period_event(');
      final snapshotSetInsert =
          closeSnapshot.indexOf('INSERT INTO hr.attendance_period_holiday_snapshot_set(');
      final snapshotInsert =
          closeSnapshot.indexOf('INSERT INTO hr.attendance_period_holiday_snapshot(');
      final sourceInsert = closeSnapshot.indexOf(
        'INSERT INTO hr.attendance_period_holiday_snapshot_rule_source(',
      );
      expect(eventInsert, isNonNegative);
      expect(snapshotSetInsert, greaterThan(eventInsert));
      expect(snapshotInsert, greaterThan(snapshotSetInsert));
      expect(sourceInsert, greaterThan(snapshotInsert));
      expect(closeSnapshot, contains("'attendance.period.event'"));
      expect(closeSnapshot, contains("event == 'closed' ? 1 : null"));
    });

    test('closed snapshot source rows fail closed when missing, extra, or inconsistent', () {
      expect(sourceReadValidation, contains('if (expectedSources == null)'));
      expect(sourceReadValidation, contains('if (sources.isNotEmpty) throw const OperationConflict()'));
      expect(
        sourceReadValidation,
        contains('sources.length != expectedSources'),
      );
      expect(sourceReadValidation, contains('if (expectedSources == 1 &&'));
      expect(sourceReadValidation, contains("sources.single['rule_id'] != row[8]"));
      expect(
        sourceReadValidation,
        contains("sources.single['effective_from'] != row[9]"),
      );
      expect(
        sourceReadValidation,
        contains("source['applicability'] != row[5]"),
      );
      expect(sourceReadValidation, contains("'combined' => expectedSources == 2"));
      expect(sourceReadValidation, contains("'company' => expectedSources == 0"));
      expect(sourceReadValidation, contains('sourceKinds.contains(\'branch\')'));
      expect(sourceReadValidation, contains('sourceKinds.contains(\'employment_type\')'));
      expect(sourceReadValidation, contains('expectedSources == 1'));
      expect(sourceReadValidation, contains('if (!validShape) throw const OperationConflict()'));
    });

    test('legacy NULL source count remains readable only without provenance rows', () {
      final legacyBranch = _section(
        sourceReadValidation,
        'if (expectedSources == null) {',
        'if (sources.length != expectedSources ||',
      );
      expect(legacyBranch, contains('if (sources.isNotEmpty) throw const OperationConflict()'));
      expect(legacyBranch, contains('continue;'));
    });

    test('database guards enforce scalar/source shape and append-only provenance', () {
      expect(migration, contains('expected_rule_source_count BETWEEN 0 AND 2'));
      expect(
        migration,
        contains('CHECK (expected_rule_source_count IS NOT NULL) NOT VALID'),
      );
      expect(migration, contains('snapshot_rule_id IS DISTINCT FROM NEW.rule_id'));
      expect(
        migration,
        contains('snapshot_rule_effective_from IS DISTINCT FROM NEW.effective_from'),
      );
      expect(
        migration,
        contains('FOREIGN KEY(company_id,close_event_id,employee_id,holiday_id)'),
      );
      expect(migration, contains('target_holiday IS DISTINCT FROM NEW.holiday_id'));
      expect(migration, contains('target_effective_from IS DISTINCT FROM NEW.effective_from'));
      expect(migration, contains("IF snapshot_source <> 'combined' AND"));
      expect(migration, contains('IF NEW.source_kind=\'branch\' THEN'));
      expect(migration, contains("ELSIF NEW.source_kind='employee' THEN"));
      expect(migration, contains('r.branch_id=snapshot_branch'));
      expect(migration, contains('r.employee_id=NEW.employee_id'));
      expect(migration, contains('r.employment_type_id=snapshot_type'));
      expect(migration, contains('latest_rule_id IS DISTINCT FROM NEW.rule_id'));
      expect(migration, contains('latest_effective_from IS DISTINCT FROM NEW.effective_from'));
      expect(
        RegExp(r'ORDER BY r\.effective_from DESC,r\.created_at DESC,r\.id DESC LIMIT 1')
            .allMatches(migration)
            .length,
        3,
      );
      expect(migration, contains("applicability_source IN ('company','combined')"));
      expect(migration, contains("applicability_source='combined' AND expected_rule_source_count=2"));
      expect(migration, contains("applicability_source='company' AND expected_rule_source_count=0"));
      expect(migration, contains("applicability_source IN ('branch','employee','employment_type')"));
      expect(migration, contains("source_kind IN ('branch','employee','employment_type')"));
      expect(migration, contains('UNIQUE(company_id,close_event_id,employee_id,holiday_id,source_kind)'));
      expect(migration, contains('NEW.source_kind IN (\'branch\',\'employment_type\')'));
      expect(migration, contains('target_applicability IS DISTINCT FROM snapshot_applicability'));
      expect(migration, contains('BEFORE UPDATE OR DELETE ON hr.attendance_period_holiday_snapshot_rule_source'));
      expect(grants, contains('hr.attendance_period_holiday_snapshot_rule_source TO hrpro_api'));
      expect(migration, contains('GRANT SELECT,INSERT ON hr.attendance_period_holiday_snapshot_rule_source TO hrpro_api'));
      expect(migration, contains('REVOKE UPDATE,DELETE ON hr.attendance_period_holiday_snapshot_rule_source FROM hrpro_api'));
    });
  });
}
