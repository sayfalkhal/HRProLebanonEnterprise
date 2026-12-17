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
  final migration = File('../db/migrations/089_employment_types.sql').readAsStringSync();
  final employmentTypeMigration = File('../db/migrations/105_f26_holiday_employment_type.sql').readAsStringSync();
  final request = File('lib/src/infrastructure/employment_type_request.dart').readAsStringSync();
  final assignments = File('lib/src/data/employment_types.dart').readAsStringSync();
  final leaveBalance = File('lib/src/data/employee_leave_balance_engine.dart').readAsStringSync();
  final scheduleTimeline = File('lib/src/data/schedule_timeline.dart').readAsStringSync();
  final apiIntegration = File('test/api_integration_test.dart').readAsStringSync();

  group('F05 employment type integrity source invariants (NOT RUN)', () {
    test('API and schema accept only the same five classifications', () {
      final fieldParser = _section(request, 'Future<Map<String, String>> _fields(', 'void _expectKeys(Map<String, dynamic> body, Set<String> expected)');
      const classifications = ['full_time', 'part_time', 'fixed_term', 'temporary', 'contractor'];
      for (final classification in classifications) {
        expect(fieldParser, contains("'$classification'"));
        expect(migration, contains("'$classification'"));
      }
      expect(fieldParser, contains('classifications.contains(classification)'));
      expect(fieldParser, contains('throw const FormatException'));
      expect(_section(migration, 'CREATE TABLE hr.employment_type (', 'ALTER TABLE hr.employment_type ENABLE ROW LEVEL SECURITY;'), contains('classification IN'));
      expect(_section(migration, 'CREATE TABLE hr.employee_employment_type_assignment (', 'CREATE INDEX employee_employment_type_timeline_idx'), contains('classification IN'));
      expect(apiIntegration, contains("final categories = ['full_time', 'part_time', 'fixed_term', 'temporary', 'contractor']"));
      expect(apiIntegration, contains('final invalidCategory = await call('));
      expect(apiIntegration, contains('expect(invalidCategory.status, 400)'));
    });

    test('catalog and assignment bodies reject extra or missing keys', () {
      final catalogParser = _section(request, 'Future<Map<String, String>> _fields(HttpRequest request)', 'void _expectKeys(Map<String, dynamic> body, Set<String> expected)');
      final assignmentParser = _section(request, "final body = await _body(request);", "final employmentType = body['employment_type_id'];");
      final keyGuard = _section(request, 'void _expectKeys(Map<String, dynamic> body, Set<String> expected)', 'String _date(Object? value)');
      expect(catalogParser, contains("_expectKeys(body, const {\n      'code',\n      'classification',\n      'name_ar',\n      'name_en',\n      'name_fr',\n    });"));
      expect(assignmentParser, contains("_expectKeys(body, const {'employment_type_id', 'effective_from'});"));
      expect(keyGuard, contains('body.keys.toSet().difference(expected).isNotEmpty'));
      expect(keyGuard, contains('expected.difference(body.keys.toSet()).isNotEmpty'));
      expect(keyGuard, contains("throw const FormatException('Unexpected request fields')"));
      expect(request, contains("jsonReply(request.response, 400, {'error': 'invalid_employment_type'});"));
      expect(request, contains("jsonReply(request.response, 400, {'error': 'invalid_employment_type_assignment'});"));
    });

    test('assignments are tenant-linked, unique by employee and date, and append-only', () {
      final assignmentSchema = _section(migration, 'CREATE TABLE hr.employee_employment_type_assignment (', 'CREATE INDEX employee_employment_type_timeline_idx');
      final guard = _section(migration, 'CREATE FUNCTION hr.guard_employee_employment_type_assignment()', 'REVOKE ALL ON FUNCTION hr.guard_employee_employment_type_assignment()');
      expect(assignmentSchema, contains('UNIQUE(company_id,employee_id,effective_from)'));
      expect(assignmentSchema, contains('FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)'));
      expect(assignmentSchema, contains('FOREIGN KEY(company_id,employment_type_id)\n    REFERENCES hr.employment_type(company_id,id)'));
      expect(assignmentSchema, contains("created_by=hr.actor_id()"));
      expect(guard, contains('type_archived IS NOT NULL'));
      expect(guard, contains("'employment type is unavailable'"));
      expect(guard, contains("'employee is unavailable'"));
      expect(guard, contains("RAISE EXCEPTION 'employment type assignments are immutable'"));
      expect(migration, contains('BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_employment_type_assignment'));
    });

    test('assignment API rechecks active same-company entities and employee version', () {
      final assign = _section(assignments, 'Future<Map<String, dynamic>> assign({', 'Future<void> _actor(Session tx, String actor)');
      expect(assign, contains('company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)'));
      expect(assign, contains('version=@version AND archived_at IS NULL'));
      expect(assign, contains('FOR UPDATE'));
      expect(assign, contains('effectiveFrom.compareTo(hireDate) < 0'));
      expect(assign, contains('company_id=CAST(@company AS uuid) AND id=CAST(@employment_type AS uuid)'));
      expect(assign, contains('AND archived_at IS NULL'));
      expect(assign, contains('FOR SHARE'));
      expect(assign, contains('if (employeeRows.isEmpty) throw const OperationConflict()'));
      expect(assign, contains('if (typeRows.isEmpty) throw const OperationConflict()'));
      expect(assign, contains('UPDATE hr.employee SET version=version+1'));
      expect(assign, contains('INSERT INTO hr.employee_employment_type_assignment('));
    });

    test('assignment copies classification labels and records effective history', () {
      final assign = _section(assignments, 'Future<Map<String, dynamic>> assign({', 'Future<void> _actor(Session tx, String actor)');
      final history = _section(assignments, 'Future<List<Map<String, dynamic>>> history({', 'Future<Map<String, dynamic>> assign({');
      expect(assign, contains('final typeRecord = typeRows.single.toColumnMap()'));
      for (final field in ['code', 'classification', 'name_ar', 'name_en', 'name_fr']) {
        expect(assign, contains("'$field': typeRecord['$field']"));
      }
      expect(assign, contains('CAST(@effective AS date)'));
      expect(assign, contains("ARRAY['employee_employment_type_assignment']"));
      expect(assign, contains("'employee.employment_type_assigned'"));
      expect(history, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(history, contains('AND employee_id=CAST(@employee AS uuid)'));
      expect(history, contains('ORDER BY effective_from DESC,created_at DESC'));
      expect(apiIntegration, contains("'effective_from': '2020-03-04'"));
      expect(apiIntegration, contains("'2024-08-05',\n                '2023-07-04'"));
      expect(apiIntegration, contains("history.body['assignments'], hasLength(5)"));
    });

    test('leave balance rules resolve the employee employment type as of each date', () {
      final selectorResolution = _section(leaveBalance, "final match = switch (rule.selectorKind)", 'if (match == null) {');
      final typeHistoryRead = _section(leaveBalance, 'final typeRows = await tx.execute(', 'if (gradeRows.length > 5000 || typeRows.length > 5000)');
      final assignmentOn = _section(leaveBalance, 'String? assignmentOn(List<_Assignment> assignments, String date)', 'int _latestIndex<T>');
      expect(selectorResolution, contains("'employment_type' => context.assignmentOn(context.employmentTypes, date)"));
      expect(selectorResolution, contains('== rule.selectorId'));
      expect(typeHistoryRead, contains('FROM hr.employee_employment_type_assignment'));
      expect(typeHistoryRead, contains('AND effective_from<=CAST(@through AS date)'));
      expect(typeHistoryRead, contains('ORDER BY effective_from,created_at,id'));
      expect(assignmentOn, contains('_latestIndex(assignments, date'));
      expect(assignmentOn, contains('if (index < 0) return null;'));
      expect(assignmentOn, contains('selected.effectiveFrom'));
      expect(assignmentOn, contains('return selected.id;'));
      expect(File('lib/src/data/employee_leaves.dart').readAsStringSync(), contains("'employment_type' => '''\n          SELECT id FROM hr.employment_type"));
    });

    test('holiday rules link by effective employee assignment and snapshot source', () {
      final resolver = _section(scheduleTimeline, 'readScheduleHolidaysByEmployee(\n  Session tx,', 'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(');
      final assignmentSchema = _section(employmentTypeMigration, 'CREATE FUNCTION hr.attendance_employment_type_is_active(', 'REVOKE ALL ON FUNCTION hr.attendance_employment_type_is_active(');
      expect(resolver, contains('FROM hr.employee_employment_type_assignment'));
      expect(resolver, contains('AND effective_from<=CAST(@to AS date)'));
      expect(resolver, contains('ORDER BY employee_id,effective_from DESC,created_at DESC,id DESC'));
      expect(resolver, contains('(assignment) => assignment![3].compareTo(date) <= 0'));
      expect(resolver, contains('rule![4] == employmentTypeId'));
      expect(resolver, contains("..['employment_type_assignment_id_at_close'] = typeAssignment?[0]"));
      expect(resolver, contains("..['employment_type_effective_from_at_close'] = typeAssignment?[3]"));
      expect(employmentTypeMigration, contains("applicability_source<>'employment_type' OR"));
      expect(assignmentSchema, contains('t.archived_at IS NULL'));
      expect(File('test/attendance_f26_combined_sources_source_test.dart').readAsStringSync(), contains("'source_kind': 'employment_type'"));
    });
  });
}
