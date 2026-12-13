import 'dart:io';

import 'package:test/test.dart';

String sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Source section not found: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('End of source section not found: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final legacyAccess = File('../db/migrations/006_company_profiles.sql')
      .readAsStringSync();
  final identity = File('../db/migrations/126_employee_identity_bindings.sql')
      .readAsStringSync();
  final shiftMigration = File('../db/migrations/127_employee_shift_requests.sql')
      .readAsStringSync();
  final requestParser = File('lib/src/infrastructure/employee_work_schedule_request.dart')
      .readAsStringSync();
  final requests = File('lib/src/data/employee_shift_requests.dart')
      .readAsStringSync();

  group('F25 identity and approval source regressions (NOT RUN)', () {
    test('can_access preserves the original company and assigned grants contract', () {
      final original = sourceSection(
        legacyAccess,
        'CREATE OR REPLACE FUNCTION hr.can_access(',
        'REVOKE ALL ON FUNCTION hr.can_access(uuid,text)',
      );
      final current = sourceSection(
        shiftMigration,
        'CREATE OR REPLACE FUNCTION hr.can_access(',
        'REVOKE ALL ON FUNCTION hr.can_access(uuid,text)',
      );
      final grants = sourceSection(
        legacyAccess,
        'CREATE FUNCTION hr.assigned_permission(',
        'REVOKE ALL ON FUNCTION hr.assigned_permission(uuid,text)',
      );

      expect(original, contains('LANGUAGE sql STABLE SECURITY DEFINER'));
      expect(original, contains('SET search_path=pg_catalog,hr'));
      expect(original, contains('c.id=p_company_id AND c.archived_at IS NULL'));
      expect(original, contains('hr.assigned_permission(p_company_id,p_permission)'));
      expect(grants, contains('g.company_id=p_company_id'));
      expect(grants, contains('g.user_id=hr.actor_id()'));
      expect(grants, contains('rp.permission=p_permission'));

      expect(current, contains('LANGUAGE sql STABLE SECURITY DEFINER'));
      expect(current, contains('SET search_path=pg_catalog,hr'));
      expect(current, contains('c.id=p_company_id AND c.archived_at IS NULL'));
      expect(current, contains('hr.assigned_permission(p_company_id,p_permission)'));
      expect(current, contains("p_permission='employee.self.shift_request'"));
      expect(current, contains('hr.employee_identity_subject(p_company_id) IS NOT NULL'));
      expect(current, isNot(contains('OR p_permission LIKE')));
      expect(current, isNot(contains('OR p_permission IS NULL')));
    });

    test('self-service subject is only an active bound employee', () {
      final subject = sourceSection(
        identity,
        'CREATE FUNCTION hr.employee_identity_subject(',
        'REVOKE ALL ON FUNCTION hr.employee_identity_subject(uuid)',
      );
      expect(subject, contains('b.status=\'active\''));
      expect(subject, contains("e.status='active'"));
      expect(subject, contains('e.archived_at IS NULL'));
      expect(subject, contains('u.disabled_at IS NULL'));
      expect(subject, contains('b.user_id=hr.actor_id()'));
      expect(subject, contains('b.company_id=p_company'));
    });

    test('requester identity and self-change reason are server-derived and required', () {
      final create = sourceSection(
        requests,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> respondToSwap({',
      );
      final parser = sourceSection(
        requestParser,
        'Map<String, Object?> parseShiftRequestChange(',
        'Map<String, Object?> _oneDaySchedule(',
      );
      final requestChecks = sourceSection(
        shiftMigration,
        'CREATE TABLE hr.employee_shift_request (',
        'CREATE INDEX employee_shift_request_requester_idx',
      );

      expect(create, contains('final subject = await _subject(tx, company)'));
      expect(create, contains("'requester': subject"));
      expect(create, isNot(contains("'requester': peerEmployee")));
      expect(parser, contains("_text(change['reason'], required: true)"));
      expect(requestChecks, contains('AND proposed_reason IS NOT NULL'));
      expect(requestChecks, contains('length(btrim(proposed_reason)) BETWEEN 1 AND 500'));
      expect(requestChecks, contains('requester_employee_id<>peer_employee_id'));
    });

    test('policy snapshots fail closed without exact branch policy and preserve ordered versions', () {
      final policySnapshot = sourceSection(
        shiftMigration,
        'CREATE FUNCTION hr.snapshot_employee_shift_approval_policy()',
        'REVOKE ALL ON FUNCTION hr.snapshot_employee_shift_approval_policy()',
      );
      final savePolicy = sourceSection(
        requests,
        'Future<Map<String, dynamic>> savePolicy({',
        'Future<Map<String, dynamic>> mine({',
      );

      expect(policySnapshot, contains('p.branch_id IS NOT DISTINCT FROM v_branch'));
      expect(policySnapshot, contains('IF NOT FOUND OR NOT v_active THEN'));
      expect(policySnapshot, contains('v_complete:=false'));
      expect(policySnapshot, contains("'policy_version',v_version"));
      expect(policySnapshot, contains("'steps',v_steps"));
      expect(policySnapshot, contains('ORDER BY s.step'));
      expect(policySnapshot, contains('NEW.approval_policy_complete:=v_complete'));
      expect(savePolicy, contains('version=version+1'));
      expect(savePolicy, contains('AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)'));
      expect(savePolicy, contains('AND version=@version'));
      expect(savePolicy, contains('step,reviewer_user_id'));
    });

    test('approval transition rejects requester or peer self-approval and requires complete approvals', () {
      final guard = sourceSection(
        shiftMigration,
        'CREATE FUNCTION hr.guard_employee_shift_request()',
        'REVOKE ALL ON FUNCTION hr.guard_employee_shift_request()',
      );

      expect(guard, contains('NEW.requester_employee_id IS DISTINCT FROM'));
      expect(guard, contains('NEW.peer_employee_id IS DISTINCT FROM'));
      expect(guard, contains('hr.employee_identity_subject(NEW.company_id)'));
      expect(guard, contains('d.actor_id=hr.actor_id()'));
      expect(guard, contains('d.reviewer_user_id=hr.actor_id()'));
      expect(guard, contains('NEW.approval_step=OLD.approval_step+1'));
      expect(guard, contains("NEW.status<>'approved' OR NOT EXISTS"));
      expect(guard, contains("d.decision IS DISTINCT FROM 'approved'"));
    });

    test('rejection decision requires a reason in the database record', () {
      final decision = sourceSection(
        shiftMigration,
        'CREATE TABLE hr.employee_shift_approval_decision (',
        'CREATE INDEX employee_shift_approval_queue_idx',
      );
      expect(decision, contains("decision IN ('approved','rejected')"));
      expect(decision, contains("decision<>'rejected' OR reason IS NOT NULL"));
      expect(decision, contains('length(btrim(reason)) BETWEEN 1 AND 500'));
    });
  });
}
