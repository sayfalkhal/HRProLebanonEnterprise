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
  final migration = File('../db/migrations/132_travel_dual_role_amendment_rejection.sql')
      .readAsStringSync();
  final guard = _section(migration,
      'CREATE OR REPLACE FUNCTION hr.guard_travel_request()',
      'REVOKE ALL ON FUNCTION hr.guard_travel_request()');

  group('F43 rejected amendment restore source invariants', () {
    test('restore authorization is computed before manager-versus-reviewer branching', () {
      final predicateStart = guard.indexOf("IF current_decision='rejected'");
      final managerBranch = guard.indexOf(
          "IF NOT hr.travel_scope_access(NEW.company_id,NEW.branch_id,'travel.manage')");
      expect(predicateStart, greaterThanOrEqualTo(0));
      expect(managerBranch, greaterThan(predicateStart));
      expect(guard.substring(predicateStart, managerBranch),
          contains('INTO amendment_restore_ok'));
      expect(guard, contains('amendment_restore_ok := false'));
      expect(guard.indexOf('INTO amendment_restore_ok'), lessThan(managerBranch));
      expect(guard, contains('AND NOT amendment_restore_ok'));
    });

    test('only the exact rejected actor, operation, and revision can restore prior state', () {
      final predicateStart = guard.indexOf("IF current_decision='rejected'");
      final managerBranch = guard.indexOf(
          "IF NOT hr.travel_scope_access(NEW.company_id,NEW.branch_id,'travel.manage')");
      final restore = guard.substring(predicateStart, managerBranch);
      for (final required in [
        "OLD.status='pending_approval'",
        "NEW.status='approved'",
        'NEW.current_revision=OLD.current_revision',
        "OLD.current_revision_kind IN ('amendment','cancellation')",
        'NEW.current_revision_kind IS NOT DISTINCT FROM OLD.current_revision_kind',
        'NEW.current_policy_id IS NOT DISTINCT FROM OLD.current_policy_id',
        'NEW.current_policy_version IS NOT DISTINCT FROM OLD.current_policy_version',
        'd.company_id=OLD.company_id',
        'd.request_id=OLD.id',
        'd.employee_id=OLD.employee_id',
        'd.revision=OLD.current_revision',
        'd.actor_id=hr.actor_id()',
        "d.decision='rejected'",
        "d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid",
        'prior.revision=OLD.current_revision-1',
        'INTO amendment_restore_ok',
      ]) {
        expect(restore, contains(required), reason: 'restore predicate must require $required');
      }
      expect(restore, isNot(contains('OR amendment_restore_ok')));
    });

    test('restore compares every request field and the prior submitter snapshot', () {
      final predicateStart = guard.indexOf("IF current_decision='rejected'");
      final managerBranch = guard.indexOf(
          "IF NOT hr.travel_scope_access(NEW.company_id,NEW.branch_id,'travel.manage')");
      final restore = guard.substring(predicateStart, managerBranch);
      for (final field in [
        'branch_id',
        'destination',
        'business_purpose',
        'departure_on',
        'return_on',
        'project_id',
        'cost_center_id',
        'estimated_amount',
        'estimated_currency',
        'submitted_by',
      ]) {
        expect(restore, contains('prior.$field'));
        expect(restore, contains('NEW.$field'));
      }
      expect(restore, contains('prior.branch_id IS NOT DISTINCT FROM NEW.branch_id'));
      expect(restore, contains('prior.submitted_by IS NOT DISTINCT FROM NEW.submitted_by'));
      expect(guard, contains('AND NOT amendment_restore_ok'));
      expect(guard, contains("RAISE EXCEPTION 'travel details require a new revision'"));
    });
  });
}
