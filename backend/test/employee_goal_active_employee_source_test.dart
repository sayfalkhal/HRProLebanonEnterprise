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
  final goals = File('lib/src/data/employee_goals.dart').readAsStringSync();
  final activeGuards =
      File('../db/migrations/136_employee_goal_active_employee_guards.sql')
          .readAsStringSync();
  final originalGuards =
      File('../db/migrations/119_employee_goals.sql').readAsStringSync();
  final employeeSchema =
      File('../db/migrations/010_employees.sql').readAsStringSync();

  final targetScope = _section(
    activeGuards,
    'CREATE OR REPLACE FUNCTION hr.employee_goal_employee_scope(',
    'REVOKE ALL ON FUNCTION hr.employee_goal_employee_scope(uuid,uuid,text)',
  );
  final targetGuard = _section(
    activeGuards,
    'CREATE FUNCTION hr.guard_employee_goal_active_target()',
    'REVOKE ALL ON FUNCTION hr.guard_employee_goal_active_target() FROM PUBLIC;',
  );
  final ownerGuard = _section(
    activeGuards,
    'CREATE FUNCTION hr.guard_employee_goal_active_revision_owner()',
    'REVOKE ALL ON FUNCTION hr.guard_employee_goal_active_revision_owner() FROM PUBLIC;',
  );
  final participantGuard = _section(
    activeGuards,
    'CREATE FUNCTION hr.guard_employee_goal_active_participant()',
    'REVOKE ALL ON FUNCTION hr.guard_employee_goal_active_participant() FROM PUBLIC;',
  );

  group('F44 active same-company goal employee source invariants (NOT RUN)', () {
    test('the shared employee scope admits only active same-company rows', () {
      expect(
        employeeSchema,
        contains("status IN ('active','suspended','terminated')"),
      );
      expect(targetScope, contains('e.company_id=p_company_id AND e.id=p_employee_id'));
      expect(targetScope, contains("e.status='active' AND e.archived_at IS NULL"));
      expect(targetScope, contains('hr.employee_has_access(e.company_id,e.id,p_permission)'));
      expect(targetScope, contains('SELECT e.branch_id FROM hr.employee e'));
    });

    test('API target, owner, and participant inputs use the active employee scope', () {
      final resolveTarget = _section(
        goals,
        'Future<List<String>?> _resolveTargetBranch(',
        'Future<List<String>?> _resolveGoalBranch(',
      );
      final requireTarget = _section(
        goals,
        'Future<void> _requireTargetAccess(',
        'Future<bool> _targetAccess(',
      );
      final create = _section(
        goals,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> revise({',
      );
      final revise = _section(
        goals,
        'Future<Map<String, dynamic>> revise({',
        'Future<Map<String, dynamic>> assign({',
      );
      final goalMutation = _section(
        goals,
        'Future<Map<String, dynamic>> _applyGoalMutation({',
        'Future<List<String>?> _resolveTargetBranch(',
      );
      final revisionInsert = _section(
        goals,
        'Future<void> _insertRevision(',
        'Future<void> _insertParticipants(',
      );
      final participantInsert = _section(
        goals,
        'Future<void> _insertParticipants(',
        'Future<void> _appendEvent(',
      );
      expect(resolveTarget, contains('hr.employee_goal_employee_scope('));
      expect(resolveTarget, contains("'employee.manage'"));
      expect(requireTarget, contains("CAST(@owner AS uuid),'employee.read_sensitive')"));
      expect(requireTarget, contains('CROSS JOIN LATERAL hr.employee_goal_employee_scope('));
      expect(requireTarget, contains("CAST(@company AS uuid),x.id,'employee.read_sensitive')"));
      expect(create, contains('_resolveTargetBranch(tx, company, fields)'));
      expect(create, contains('await _requireTargetAccess(tx, company, fields)'));
      expect(create, contains('_insertRevision('));
      expect(create, contains('_insertParticipants('));
      expect(revise, contains('_applyGoalMutation('));
      expect(revise, contains('_insertRevision('));
      expect(revise, contains('_insertParticipants('));
      expect(goalMutation, contains('_resolveGoalBranch(tx, company, goal)'));
      expect(revisionInsert, contains('INSERT INTO hr.employee_goal_revision'));
      expect(participantInsert, contains('INSERT INTO hr.employee_goal_revision_participant'));
    });

    test('direct goal-target inserts require the exact active employee', () {
      expect(targetGuard, contains("IF NEW.scope_kind='employee' THEN"));
      expect(targetGuard, contains('e.company_id=NEW.company_id AND e.id=NEW.employee_id'));
      expect(targetGuard, contains("e.status='active' AND e.archived_at IS NULL"));
      expect(targetGuard, contains('FOR SHARE'));
      expect(targetGuard, contains('IF NOT FOUND THEN'));
      expect(targetGuard, contains("RAISE EXCEPTION 'goal employee target unavailable'"));
      expect(
        activeGuards,
        contains('BEFORE INSERT ON hr.employee_goal\n  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_active_target()'),
      );
      expect(originalGuards, contains('CREATE TRIGGER employee_goal_guard'));
    });

    test('direct revision-owner inserts lock the goal then require an active owner', () {
      final goalLock = ownerGuard.indexOf('FROM hr.employee_goal g');
      final ownerLock = ownerGuard.indexOf('FROM hr.employee e');
      expect(goalLock, isNonNegative);
      expect(ownerLock, greaterThan(goalLock));
      expect(ownerGuard, contains('g.company_id=NEW.company_id AND g.id=NEW.goal_id'));
      expect(ownerGuard, contains('FOR UPDATE'));
      expect(ownerGuard, contains('e.company_id=NEW.company_id AND e.id=NEW.owner_employee_id'));
      expect(ownerGuard, contains("e.status='active' AND e.archived_at IS NULL"));
      expect(ownerGuard, contains('FOR SHARE'));
      expect(ownerGuard, contains("RAISE EXCEPTION 'goal owner unavailable'"));
      expect(
        activeGuards,
        contains('BEFORE INSERT ON hr.employee_goal_revision\n  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_active_revision_owner()'),
      );
      expect(originalGuards, contains('CREATE TRIGGER employee_goal_revision_guard'));
    });

    test('direct participant inserts lock the goal then require an active participant', () {
      final goalLock = participantGuard.indexOf('FROM hr.employee_goal g');
      final participantLock = participantGuard.indexOf('FROM hr.employee e');
      expect(goalLock, isNonNegative);
      expect(participantLock, greaterThan(goalLock));
      expect(participantGuard, contains('g.company_id=NEW.company_id AND g.id=NEW.goal_id'));
      expect(participantGuard, contains('FOR UPDATE'));
      expect(participantGuard, contains('e.company_id=NEW.company_id AND e.id=NEW.employee_id'));
      expect(participantGuard, contains("e.status='active' AND e.archived_at IS NULL"));
      expect(participantGuard, contains('FOR SHARE'));
      expect(participantGuard, contains("RAISE EXCEPTION 'goal participant unavailable'"));
      expect(
        activeGuards,
        contains('BEFORE INSERT ON hr.employee_goal_revision_participant\n  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_active_participant()'),
      );
      expect(originalGuards, contains('CREATE TRIGGER employee_goal_participant_guard'));
    });
  });
}
