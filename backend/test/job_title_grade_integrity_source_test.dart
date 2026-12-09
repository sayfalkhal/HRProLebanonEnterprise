import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, greaterThanOrEqualTo(0), reason: 'missing source marker: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source marker: $end');
  return source.substring(startAt, endAt);
}

void _expectAssignmentIntegrity({
  required String source,
  required String entity,
  required String method,
  required String table,
  required String targetTable,
  required String targetId,
  required String snapshotCode,
  required String historyField,
  required String auditAction,
}) {
  final assignment = _section(
    source,
    'Future<Map<String, dynamic>> $method(',
    'Future<void> _actor(',
  );
  expect(assignment, contains('=> operations.apply('));
  expect(assignment, contains("permission: 'employee.manage'"));
  expect(assignment, contains('scopeEmployee: employee'));
  expect(assignment, contains("scopePermissions: ['employee.manage']"));
  expect(assignment, contains('canonicalInput: jsonEncode(['));
  expect(assignment, contains("'employee.$entity.assign'"));
  expect(assignment, contains('effectiveFrom'));

  final employeeQuery = assignment.indexOf('FROM hr.employee\n');
  final targetQuery = assignment.indexOf('FROM $targetTable');
  final employeeUpdate = assignment.indexOf('UPDATE hr.employee SET version=version+1');
  final targetInsert = assignment.indexOf('INSERT INTO $table(');
  final employeeHistory = assignment.indexOf('INSERT INTO hr.employee_history(');
  final audit = assignment.indexOf("'$auditAction'");
  expect(employeeQuery, greaterThanOrEqualTo(0));
  expect(targetQuery, greaterThan(employeeQuery));
  expect(employeeUpdate, greaterThan(targetQuery));
  expect(targetInsert, greaterThan(targetQuery));
  expect(targetInsert, greaterThan(employeeUpdate));
  expect(employeeHistory, greaterThan(targetInsert));
  expect(audit, greaterThan(employeeHistory));

  final employeeLock = assignment.substring(
    assignment.lastIndexOf('SELECT version FROM hr.employee', employeeQuery),
    assignment.indexOf('parameters:', employeeQuery),
  );
  for (final required in [
    'company_id=CAST(@company AS uuid)',
    'id=CAST(@employee AS uuid)',
    'version=@version',
    'archived_at IS NULL',
    'FOR UPDATE',
  ]) {
    expect(employeeLock, contains(required), reason: '$entity employee lock must enforce $required');
  }

  final targetLock = assignment.substring(
    assignment.lastIndexOf('SELECT id::text,code,name_ar,name_en,name_fr', targetQuery),
    assignment.indexOf('parameters:', targetQuery),
  );
  for (final required in [
    'company_id=CAST(@company AS uuid)',
    'id=CAST(@$targetId AS uuid)',
    'archived_at IS NULL',
    'FOR SHARE',
  ]) {
    expect(targetLock, contains(required), reason: '$entity target lock must enforce $required');
  }

  final assignmentInsert = assignment.substring(targetInsert, employeeHistory);
  for (final required in [
    'effective_from,',
    'CAST(@effective AS date)',
    '@version,',
    snapshotCode,
    'name_ar',
    'name_en',
    'name_fr',
  ]) {
    expect(assignmentInsert, contains(required), reason: '$entity snapshot must include $required');
  }
  expect(assignment, contains("ARRAY['$historyField']"));
  expect(assignment, contains('version=version+1'));
  expect(assignment, contains('employee_version'));
}

void main() {
  final titles = File('lib/src/data/job_titles.dart').readAsStringSync();
  final grades = File('lib/src/data/employee_grades.dart').readAsStringSync();
  final titleMigration = File('../db/migrations/087_job_titles.sql').readAsStringSync();
  final gradeMigration = File('../db/migrations/088_employee_grades.sql').readAsStringSync();

  group('F04 job-title and grade integrity source guards', () {
    test('catalog reads are company-scoped and expose management capability', () {
      for (final entry in [
        (source: titles, table: 'hr.job_title'),
        (source: grades, table: 'hr.employee_grade'),
      ]) {
        final list = _section(
          entry.source,
          'Future<({List<Map<String, dynamic>> items, bool canManage})> list(',
          'Future<Map<String, dynamic>> create(',
        );
        expect(list, contains('_actor(tx, actor)'));
        expect(list, contains("'employee.read'"));
        expect(list, contains("'employee.manage'"));
        expect(list, contains('WHERE company_id=CAST(@company AS uuid)'));
        expect(list, contains('canManage: access.single[1] == true'));
        expect(list, contains('FROM ${entry.table}'));
      }
    });

    test('title and grade assignments lock and version the same active employee', () {
      _expectAssignmentIntegrity(
        source: titles,
        entity: 'job_title',
        method: 'assign',
        table: 'hr.employee_job_title_assignment',
        targetTable: 'hr.job_title',
        targetId: 'title',
        snapshotCode: "titleRecord['code']",
        historyField: 'job_title_assignment',
        auditAction: 'employee.job_title_assigned',
      );
      _expectAssignmentIntegrity(
        source: grades,
        entity: 'grade',
        method: 'assign',
        table: 'hr.employee_grade_assignment',
        targetTable: 'hr.employee_grade',
        targetId: 'grade',
        snapshotCode: "gradeRecord['code']",
        historyField: 'employee_grade_assignment',
        auditAction: 'employee.grade_assigned',
      );
    });

    test('history is permission-checked and scoped to company and employee', () {
      for (final entry in [
        (source: titles, table: 'hr.employee_job_title_assignment'),
        (source: grades, table: 'hr.employee_grade_assignment'),
      ]) {
        final history = _section(
          entry.source,
          'Future<List<Map<String, dynamic>>> history(',
          'Future<Map<String, dynamic>> assign(',
        );
        expect(history, contains('_actor(tx, actor)'));
        expect(history, contains('hr.employee_has_access('));
        expect(history, contains("CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read'"));
        expect(history, contains("CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage'"));
        expect(history, contains('FROM ${entry.table}'));
        expect(history, contains('company_id=CAST(@company AS uuid)'));
        expect(history, contains('employee_id=CAST(@employee AS uuid)'));
        expect(history, contains('ORDER BY effective_from DESC,created_at DESC'));
      }
    });

    test('assignment tables enforce unique effective dates and append-only history', () {
      for (final entry in [
        (
          migration: titleMigration,
          table: 'employee_job_title_assignment',
          targetArchived: 'title_archived IS NOT NULL',
        ),
        (
          migration: gradeMigration,
          table: 'employee_grade_assignment',
          targetArchived: 'grade_archived IS NOT NULL',
        ),
      ]) {
        expect(
          entry.migration,
          contains('UNIQUE(company_id,employee_id,effective_from)'),
        );
        expect(entry.migration, contains('CREATE TRIGGER ${entry.table}_guard'));
        expect(entry.migration, contains('BEFORE INSERT OR UPDATE OR DELETE ON hr.${entry.table}'));
        expect(entry.migration, contains('assignments are immutable'));
        expect(entry.migration, contains(entry.targetArchived));
        expect(entry.migration, contains('employee_archived IS NOT NULL'));
      }
    });

    test('catalog edits are versioned and audited with previous and new values', () {
      for (final entry in [
        (source: titles, table: 'hr.job_title', action: 'job_title.edit'),
        (source: grades, table: 'hr.employee_grade', action: 'employee_grade.edit'),
      ]) {
        final change = _section(
          entry.source,
          'Future<Map<String, dynamic>> change(',
          'Future<List<Map<String, dynamic>>> history(',
        );
        expect(change, contains('=> operations.apply('));
        expect(change, contains("permission: 'employee.manage'"));
        expect(change, contains('version=@version'));
        expect(change, contains('archived_at IS NULL'));
        expect(change, contains('FOR UPDATE'));
        expect(change, contains('version=version+1'));
        expect(change, contains('previous.single.toColumnMap()'));
        expect(change, contains('_audit('));
        expect(change, contains(entry.action));
        expect(change, contains('UPDATE ${entry.table}'));
        final audit = _section(entry.source, 'Future<void> _audit(', '  }\n}');
        expect(audit, contains("'previous': previous"));
        expect(audit, contains("'new': current"));
        expect(audit, contains('jsonEncode('));
      }
    });
  });
}
