import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, greaterThanOrEqualTo(0), reason: 'missing source marker: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source marker: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final migration125 = File('../db/migrations/125_employee_performance_cycles.sql')
      .readAsStringSync();
  final migration133 = File('../db/migrations/133_employee_performance_cycle_subject_event.sql')
      .readAsStringSync();
  final data = File('lib/src/data/employee_performance_cycles.dart')
      .readAsStringSync();

  group('F45 performance-cycle subject event source guards', () {
    test('subject assignment requires an exact immutable event at deferred commit', () {
      final guard = _section(migration133,
          'CREATE FUNCTION hr.require_employee_performance_cycle_subject_event()',
          'REVOKE ALL ON FUNCTION hr.require_employee_performance_cycle_subject_event()');
      expect(guard, contains('IF NOT EXISTS ('));
      for (final required in [
        'e.company_id=NEW.company_id',
        'e.cycle_id=NEW.cycle_id',
        'e.scope_branch_id IS NOT DISTINCT FROM NEW.scope_branch_id',
        'e.version=NEW.assignment_version',
        "e.action='subject_assigned'",
        'e.subject_id=NEW.id',
        'e.actor_id=NEW.assigned_by',
      ]) {
        expect(guard, contains(required), reason: 'deferred event must match $required');
      }
      expect(guard, contains('performance cycle subject assignment event missing'));
      expect(migration133, contains('CREATE CONSTRAINT TRIGGER employee_performance_cycle_subject_event_required'));
      expect(migration133, contains('AFTER INSERT ON hr.employee_performance_cycle_subject'));
      expect(migration133, contains('DEFERRABLE INITIALLY DEFERRED'));
      expect(migration133, contains('EXECUTE FUNCTION hr.require_employee_performance_cycle_subject_event()'));
    });

    test('event validation and receipt guards reject missing scope, actor, version, or operation matches', () {
      final eventGuard = _section(migration125,
          'CREATE FUNCTION hr.guard_employee_performance_cycle_event()',
          'REVOKE ALL ON FUNCTION hr.guard_employee_performance_cycle_event()');
      expect(eventGuard, contains('NEW.scope_branch_id IS DISTINCT FROM cycle_row.branch_id'));
      expect(eventGuard, contains('NEW.version IS DISTINCT FROM cycle_row.version'));
      expect(eventGuard, contains('NEW.actor_id IS DISTINCT FROM hr.actor_id()'));
      expect(eventGuard, contains("NEW.operation_id IS DISTINCT FROM\n        NULLIF(current_setting('hr.operation_id',true),'')::uuid"));
      expect(eventGuard, contains("NEW.action='subject_assigned'"));
      expect(eventGuard, contains('s.id=NEW.subject_id AND s.assignment_version=NEW.version'));
      expect(eventGuard, contains('performance cycle event subject mismatch'));

      final receipt = _section(migration125,
          'CREATE FUNCTION hr.require_employee_performance_cycle_receipt()',
          'REVOKE ALL ON FUNCTION hr.require_employee_performance_cycle_receipt()');
      for (final required in [
        'r.company_id=NEW.company_id',
        'r.user_id=NEW.actor_id',
        'r.operation_id=NEW.operation_id',
        "r.permission='employee.manage'",
        'r.response IS NOT NULL',
        'r.scope_branch_ids IS NOT DISTINCT FROM expected_branches',
        "ARRAY['employee.manage','employee.read_sensitive']::text[]",
      ]) {
        expect(receipt, contains(required), reason: 'receipt must match $required');
      }
      expect(migration125, contains('CREATE CONSTRAINT TRIGGER employee_performance_cycle_event_receipt_required'));
      expect(migration125, contains('DEFERRABLE INITIALLY DEFERRED FOR EACH ROW'));
    });

    test('API assignment bumps the locked cycle then appends subject and event in one receipt transaction', () {
      final assign = _section(data, 'Future<Map<String, dynamic>> assignSubject(',
          'Future<Map<String, dynamic>> transition(');
      expect(assign, contains('=> operations.apply('));
      expect(assign, contains("permission: 'employee.manage'"));
      expect(assign, contains("scopePermissions: const ['employee.manage', 'employee.read_sensitive']"));
      expect(assign, contains('canonicalInput: jsonEncode(['));
      expect(assign, contains('FOR UPDATE'));
      final cycleUpdate = assign.indexOf('UPDATE hr.employee_performance_cycle');
      final subjectInsert = assign.indexOf('INSERT INTO hr.employee_performance_cycle_subject');
      final eventInsert = assign.indexOf("action: 'subject_assigned'");
      expect(cycleUpdate, greaterThanOrEqualTo(0));
      expect(subjectInsert, greaterThan(cycleUpdate));
      expect(eventInsert, greaterThan(subjectInsert));
      expect(assign, contains('assignment_version'));
      expect(assign, contains('cycle_version'));
    });
  });
}
