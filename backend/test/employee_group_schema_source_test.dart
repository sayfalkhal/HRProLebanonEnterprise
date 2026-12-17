import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File('../db/migrations/156_employee_groups.sql')
      .readAsStringSync();
  final data = File('lib/src/data/employee_groups.dart').readAsStringSync();

  group('employee group schema source invariants (NOT RUN)', () {
    test('catalog and dated membership are company scoped', () {
      final catalog = migration.substring(
        migration.indexOf('CREATE TABLE hr.employee_group ('),
        migration.indexOf('ALTER TABLE hr.employee_group ENABLE ROW LEVEL SECURITY;'),
      );
      final assignments = migration.substring(
        migration.indexOf('CREATE TABLE hr.employee_group_assignment ('),
        migration.indexOf('CREATE INDEX employee_group_assignment_timeline_idx'),
      );
      expect(catalog, contains('UNIQUE(company_id,id)'));
      expect(catalog, contains('UNIQUE(company_id,code)'));
      expect(assignments, contains('UNIQUE(company_id,employee_id,employee_group_id,effective_from)'));
      expect(assignments, contains('membership_active boolean NOT NULL'));
      expect(assignments, contains('employee_version integer NOT NULL'));
      expect(assignments, contains('FOREIGN KEY(company_id,employee_id)'));
      expect(assignments, contains('FOREIGN KEY(company_id,employee_group_id)'));
    });

    test('membership events cannot be updated or deleted', () {
      final guard = migration.substring(
        migration.indexOf('CREATE FUNCTION hr.guard_employee_group_assignment()'),
        migration.indexOf('REVOKE ALL ON FUNCTION hr.guard_employee_group_assignment()'),
      );
      expect(guard, contains('employee group assignments are immutable'));
      expect(guard, contains('BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_group_assignment'));
      expect(guard, contains("group_archived IS NOT NULL"));
      expect(guard, contains('NEW.membership_active AND group_archived IS NOT NULL'));
      expect(guard, contains("employee_archived IS NOT NULL"));
    });

    test('data layer resolves group history by effective date and appends transitions', () {
      expect(data, contains('Future<List<Map<String, dynamic>>> history'));
      expect(data, contains('effective_from<=CAST(@as_of AS date)'));
      expect(data, contains('Future<Map<String, dynamic>> setMembership'));
      expect(data, contains('membership_active FROM hr.employee_group_assignment'));
      expect(data, contains('wasActive == active'));
      expect(data, contains('INSERT INTO hr.employee_group_assignment'));
      expect(data, contains('INSERT INTO hr.audit_event'));
      expect(data, contains('IdempotentOperations(pool)'));
    });

    test('leave and holiday rules reference company-scoped group targets', () {
      expect(migration, contains('company_leave_balance_policy_employee_group_rule'));
      expect(migration, contains('FOREIGN KEY(company_id,employee_group_id)'));
      expect(migration, contains("selector->>'kind'='employee_group'"));
      expect(migration, contains('ADD COLUMN employee_group_id uuid'));
      expect(migration, contains('ADD COLUMN employee_group_id uuid'));
      expect(migration, contains('ADD COLUMN employee_group_assignment_id uuid'));
      expect(migration, contains('ADD COLUMN membership_effective_from date'));
      expect(migration, contains("NEW.source_kind='employee_group'"));
      expect(migration, contains('latest_assignment IS DISTINCT FROM NEW.employee_group_assignment_id'));
      expect(migration, contains('source_kind=\'employee_group\' AND employee_group_id IS NOT NULL'));
      expect(migration, contains('attendance_holiday_rule_exactly_one_target_check'));
      expect(migration, contains("('company','combined','employee_group')"));
      expect(migration, contains('CREATE FUNCTION hr.attendance_has_hidden_group_holiday_rule('));
      expect(migration, contains('REVOKE ALL ON FUNCTION hr.attendance_has_hidden_group_holiday_rule('));
      expect(migration, contains('GRANT EXECUTE ON FUNCTION hr.attendance_has_hidden_group_holiday_rule'));
    });
  });
}
