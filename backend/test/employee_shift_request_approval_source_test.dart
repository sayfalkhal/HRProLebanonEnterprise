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
  final route = File('lib/src/infrastructure/employee_shift_request_request.dart')
      .readAsStringSync();
  final requests = File('lib/src/data/employee_shift_requests.dart')
      .readAsStringSync();
  final operations = File('lib/src/application/idempotent_operations.dart')
      .readAsStringSync();
  final schedules = File('lib/src/data/employee_work_schedules.dart')
      .readAsStringSync();
  final foundationMigration = File('../db/migrations/127_employee_shift_requests.sql')
      .readAsStringSync();
  final migration = File('../db/migrations/128_employee_shift_approval_atomic_apply.sql')
      .readAsStringSync();
  final hostGrants = File('../deploy/host/grant-runtime-role.sql')
      .readAsStringSync();
  final devDbGrants = File('../tools/start-dev-db.ps1').readAsStringSync();

  group('F25 approval queue and atomic apply source regressions (NOT RUN)', () {
    test('review queue is scoped to the globally next branch-local stage', () {
      final queue = sourceSection(
        requests,
        'Future<Map<String, dynamic>> reviewQueue({',
        'Future<Map<String, dynamic>> decide({',
      );
      final where = sourceSection(
        queue,
        'WHERE r.company_id=CAST(@company AS uuid)',
        'ORDER BY r.effective_on,r.id,d.branch_order,d.step',
      );
      final routeCase = sourceSection(
        route,
        'if (reviewQueue != null && request.method == \'GET\')',
        'if (requests != null) {',
      );

      expect(routeCase, contains('shifts.reviewQueue(actor: actor, company: company)'));
      expect(routeCase, contains('_noQuery(request)'));
      expect(where, contains('d.decision IS NULL AND d.reviewer_user_id=CAST(@actor AS uuid)'));
      expect(where, contains("hr.can_access_branch(r.company_id,d.branch_id,'employee.manage')"));
      expect(where, contains("hr.can_access_branch(r.company_id,d.branch_id,'employee.read_sensitive')"));
      expect(where, isNot(contains("hr.can_access_branch(r.company_id,r.requester_branch_id,'employee.manage')")));
      expect(where, isNot(contains("hr.can_access_branch(r.company_id,r.peer_branch_id,'employee.manage')")));
      expect(queue, contains('AS can_read_requester'));
      expect(queue, contains('AS can_read_peer'));
      expect(queue, contains("CASE WHEN r.requester_branch_id IS NULL"));
      expect(queue, contains("CASE WHEN r.peer_employee_id IS NULL THEN true"));
      expect(queue, contains('requester_employee_no\': row[17] == true ? row[6] : null'));
      expect(queue, contains("'peer_employee_no': row[18] == true ? row[7] : null"));
      expect(where, contains('prior.branch_order<d.branch_order OR'));
      expect(where, contains('(prior.branch_order=d.branch_order AND prior.step<d.step)'));
      expect(where, contains("prior.decision IS DISTINCT FROM 'approved'"));
      expect(where, contains('p.version<>stale.policy_version'));
    });

    test('decision route validates rejection reason and operation version', () {
      final decisionRoute = sourceSection(
        route,
        "if (id != null && action == 'approval-decision' && request.method == 'POST')",
        'if (eligible != null && request.method == \'GET\')',
      );
      final decisionParser = sourceSection(
        decisionRoute,
        "final decision = body['decision'];",
        'jsonReply(request.response, 200, await shifts.decide(',
      );

      expect(decisionRoute, contains("_keys(body, {'decision','reason'})"));
      expect(decisionRoute, contains("_text(body['reason'], required: true)"));
      expect(decisionRoute, contains('version: expectedVersion(request)'));
      expect(decisionRoute, contains('operation: operationId(request)'));
      expect(decisionParser, contains("if (decision == 'rejected')"));
    });

    test('database decision row requires a bounded rejection reason', () {
      final decisionSchema = sourceSection(
        foundationMigration,
        'CREATE TABLE hr.employee_shift_approval_decision (',
        'CREATE INDEX employee_shift_approval_queue_idx',
      );

      expect(decisionSchema, contains("decision IN ('approved','rejected')"));
      expect(decisionSchema, contains("decision<>'rejected' OR reason IS NOT NULL"));
      expect(decisionSchema, contains('length(btrim(reason)) BETWEEN 1 AND 500'));
    });

    test('decision is serialized to the assigned stage and replays from receipt scope', () {
      final decide = sourceSection(
        requests,
        'Future<Map<String, dynamic>> decide({',
        'Future<Map<String, dynamic>> _updateApprovalStatus(',
      );
      final resolveScope = sourceSection(
        decide,
        'resolveScopeBranches: (tx) async {',
        'canonicalInput:',
      );
      final applyHelper = sourceSection(
        operations,
        'Future<Map<String, dynamic>> apply({',
        'static Future<void> acquireAuthorizationGate(',
      );

      expect(decide, contains("permission: 'employee.manage'"));
      expect(decide, contains("scopePermissions: const ['employee.manage', 'employee.read_sensitive']"));
      expect(decide, contains('scope_branch_ids'));
      expect(decide, contains("'employee.shift_request.approval_decision',request,version,decision,reason"));
      expect(resolveScope, contains('SELECT to_json(scope_branch_ids)::text FROM hr.operation_receipt'));
      expect(resolveScope, contains('operation_id=CAST(@operation AS uuid)'));
      expect(resolveScope, contains("AND permission='employee.manage'"));
      expect(resolveScope, contains('return storedScopes == null'));
      expect(resolveScope, contains('SELECT d.branch_id::text'));
      expect(resolveScope, contains('d.reviewer_user_id=CAST(@actor AS uuid) AND d.decision IS NULL'));
      expect(resolveScope, contains('prior.branch_order<d.branch_order OR'));
      expect(resolveScope, contains('(prior.branch_order=d.branch_order AND prior.step<d.step)'));
      expect(resolveScope, contains('return branch == null ? null : [branch.toLowerCase()]'));
      expect(applyHelper, contains('final resolved = await resolveScopeBranches(transaction)'));
      expect(applyHelper, contains('SELECT response::text'));
      expect(applyHelper, contains('request_digest = @digest AND permission = @permission'));
      expect(applyHelper, contains('return pool.runTx(applyToTransaction)'));
    });

    test('stale, wrong-stage, and self-approval decisions fail before approval mutation', () {
      final decide = sourceSection(
        requests,
        'Future<Map<String, dynamic>> decide({',
        'Future<Map<String, dynamic>> _updateApprovalStatus(',
      );
      final guard = sourceSection(
        migration,
        'CREATE OR REPLACE FUNCTION hr.guard_employee_shift_approval_decision()',
        'REVOKE ALL ON FUNCTION hr.guard_employee_shift_approval_decision()',
      );

      expect(decide, contains('if (row[12] != version'));
      expect(decide, contains("row[9] == 'swap' && row[11] == 'pending'"));
      expect(decide, contains("row[9] == 'swap' && row[18] != 'accepted'"));
      expect(decide, contains('if (subject != null && (subject == row[1] || subject == row[5]))'));
      expect(decide, contains('final next = approvalRows[nextIndex]'));
      expect(decide, contains('if (next[6] != actor)'));
      expect(decide, contains("return before && step[7] != 'approved'"));
      expect(decide, contains('(step[1] as int) < (next[1] as int)'));
      expect(decide, contains('(step[1] == next[1] && (step[5] as int) < (next[5] as int))'));
      expect(guard, contains('NEW.reviewer_user_id IS DISTINCT FROM hr.actor_id()'));
      expect(guard, contains('NEW.actor_id IS DISTINCT FROM hr.actor_id()'));
      expect(guard, contains('OLD.policy_version IS DISTINCT FROM NEW.policy_version'));
      expect(guard, contains("v_request.kind='swap' AND v_request.peer_decision IS DISTINCT FROM 'accepted'"));
      expect(guard, contains('v_request.requester_employee_id=hr.employee_identity_subject(NEW.company_id)'));
      expect(guard, contains('v_request.peer_employee_id=hr.employee_identity_subject(NEW.company_id)'));
      expect(guard, contains('earlier.branch_order=NEW.branch_order'));
      expect(guard, contains("earlier.decision IS DISTINCT FROM 'approved'"));
    });

    test('cross-branch approval checks every branch stage without broadening reviewer scope', () {
      final decide = sourceSection(
        requests,
        'Future<Map<String, dynamic>> decide({',
        'Future<Map<String, dynamic>> _updateApprovalStatus(',
      );
      final queue = sourceSection(
        requests,
        'Future<Map<String, dynamic>> reviewQueue({',
        'Future<Map<String, dynamic>> decide({',
      );
      final applyValid = sourceSection(
        migration,
        'CREATE FUNCTION hr.employee_shift_request_apply_valid(',
        'REVOKE ALL ON FUNCTION hr.employee_shift_request_apply_valid(uuid,uuid)',
      );

      expect(decide, contains('ORDER BY d.branch_order,d.step'));
      expect(decide, contains('approvalRows.any((step) =>'));
      expect(decide, contains('step[8] != step[4] || step[9] != true'));
      expect(decide, contains('final remaining = approvalRows.where'));
      expect(queue, contains('d.branch_id'));
      expect(applyValid, contains('d.branch_id'));
      expect(applyValid, contains("'employee.manage'"));
      expect(applyValid, contains("'employee.read_sensitive'"));
      expect(applyValid, contains('d.actor_id,d.branch_id'));
      expect(applyValid, contains('p.branch_id IS DISTINCT FROM d.branch_id'));
      expect(applyValid, contains("d.decision IS DISTINCT FROM 'approved'"));
    });

    test('only final approval applies schedules atomically after fresh validation', () {
      final decide = sourceSection(
        requests,
        'Future<Map<String, dynamic>> decide({',
        'Future<Map<String, dynamic>> _updateApprovalStatus(',
      );
      final applyContext = sourceSection(
        migration,
        'CREATE FUNCTION hr.begin_employee_shift_request_apply(',
        'REVOKE ALL ON FUNCTION hr.begin_employee_shift_request_apply(uuid,uuid)',
      );
      final validation = sourceSection(
        migration,
        'CREATE FUNCTION hr.employee_shift_request_apply_valid(',
        'REVOKE ALL ON FUNCTION hr.employee_shift_request_apply_valid(uuid,uuid)',
      );

      expect(decide, contains('await lockAttendanceCompany(tx, company)'));
      expect(decide, contains('FOR UPDATE'));
      expect(decide, contains('if (remaining)'));
      expect(decide, contains('SELECT hr.begin_employee_shift_request_apply('));
      expect(decide, contains('if (applyContext.single[0] != true)'));
      expect(decide, contains('_lockApprovedEmployees(tx, company, employeeIds)'));
      expect(decide, contains('await schedules.applyApprovedShiftRequestChange('));
      expect(decide, contains("_dateOpen(tx, company, date, overnight)"));
      expect(decide, contains('transaction: tx, actor: actor'));
      expect(decide, contains("final result = await _updateApprovalStatus(\n        tx, company, request, version, 'approved'"));
      expect(decide, contains('final change = await cipher.decrypt('));
      expect(decide, contains('schedule: schedulePayload'));
      expect(decide, contains('overrideKind: overrideKind!'));
      expect(decide, contains('final first = _schedulePayload(requesterSchedule!);'));
      expect(decide, contains('schedule: second, overrideKind: \'work\''));
      expect(decide, contains('schedule: first, overrideKind: \'work\''));
      expect(applyContext, contains('LANGUAGE plpgsql VOLATILE SECURITY DEFINER'));
      expect(applyContext, contains('SET search_path=pg_catalog,hr'));
      expect(applyContext, contains('ORDER BY e.id FOR UPDATE'));
      expect(applyContext, contains('hr.employee_shift_request_apply_valid(p_company,p_request)'));
      expect(applyContext, contains('transaction_id,backend_pid,company_id,request_id,actor_id,operation_id'));
      expect(validation, contains("last_step.decision='approved'"));
      expect(validation, contains('r.peer_decision'));
      expect(validation, contains("'accepted'"));
      expect(validation, contains('hr.employee_shift_request_date_open(p_company,r.effective_on,false)'));
      expect(validation, contains('p.version<>d.policy_version'));
      expect(validation, contains("e.status='active' AND e.archived_at IS NULL"));
      expect(validation, contains('e.branch_id IS NOT DISTINCT FROM r.requester_branch_id'));
      expect(migration, contains('REVOKE ALL ON FUNCTION hr.begin_employee_shift_request_apply(uuid,uuid) FROM PUBLIC'));
      expect(migration, contains('GRANT EXECUTE ON FUNCTION hr.complete_employee_shift_request_apply(uuid,uuid)'));
      expect(foundationMigration, contains('GRANT EXECUTE ON FUNCTION hr.employee_shift_request_employee'));
      expect(migration, contains('REVOKE ALL ON hr.employee_shift_request_apply_context FROM hrpro_api'));
      expect(migration, contains('REVOKE ALL ON hr.employee_shift_request_apply_item FROM hrpro_api'));
      expect(migration, contains('REVOKE ALL ON hr.employee_shift_request_apply_item FROM hr_dev_api'));
      expect(migration, contains('GRANT EXECUTE ON FUNCTION hr.employee_shift_actor_on_request'));
      expect(migration, contains('begin_employee_shift_request_apply(uuid,uuid),hr.employee_shift_request_apply_allowed'));
      expect(hostGrants, contains('REVOKE ALL ON hr.employee_shift_request_apply_item FROM hrpro_api'));
      expect(devDbGrants, contains('REVOKE ALL ON hr.employee_shift_request_apply_context, hr.employee_shift_request_apply_item FROM hr_dev_api'));
    });

    test('schedule writes share the request transaction and remain protected by apply context', () {
      final apply = sourceSection(
        schedules,
        'Future<Map<String, dynamic>> applyApprovedShiftRequestChange(',
        'Future<Map<String, dynamic>> _appendChange(',
      );
      final requestApply = sourceSection(
        migration,
        'CREATE FUNCTION hr.employee_shift_request_apply_allowed(',
        'REVOKE ALL ON FUNCTION hr.employee_shift_request_apply_allowed(uuid,uuid)',
      );
      final scheduleGuard = sourceSection(
        migration,
        'CREATE FUNCTION hr.guard_employee_shift_request_apply_schedule()',
        'REVOKE ALL ON FUNCTION hr.guard_employee_shift_request_apply_schedule()',
      );
      final decide = sourceSection(
        requests,
        'Future<Map<String, dynamic>> decide({',
        'Future<Map<String, dynamic>> _updateApprovalStatus(',
      );

      expect(apply, contains('required Session transaction'));
      expect(apply, contains('FROM hr.employee WHERE company_id=CAST(@company AS uuid)'));
      expect(apply, contains('AND id=CAST(@employee AS uuid) AND version=@version'));
      expect(apply, contains('return _appendChange(\n      transaction'));
      expect(requestApply, contains('JOIN hr.employee_shift_request_apply_context c'));
      expect(requestApply, contains('r.requester_employee_id=p_employee OR r.peer_employee_id=p_employee'));
      expect(requestApply, contains('hr.employee_shift_request_apply_valid(p_company,r.id)'));
      expect(requestApply, contains('c.actor_id=hr.actor_id()'));
      expect(requestApply, contains("c.operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid"));
      expect(requestApply, contains('c.transaction_id=txid_current()'));
      expect(requestApply, contains('c.backend_pid=pg_backend_pid()'));
      expect(decide, contains('SELECT hr.end_employee_shift_request_apply('));
      expect(scheduleGuard, contains('NEW.effective_from IS DISTINCT FROM request_date'));
      expect(scheduleGuard, contains('NEW.override_kind IS NULL OR NEW.override_kind NOT IN'));
      expect(scheduleGuard, contains('NEW.created_by IS DISTINCT FROM hr.actor_id()'));
      final append = sourceSection(
        schedules,
        'Future<Map<String, dynamic>> _appendChange(',
        'Future<String?> _requireUnclosedScheduleDates(',
      );
      expect(append, contains('requireNoNewScheduleConflicts('));
      expect(append, contains("'employee_schedule_changed'"));
      expect(append, contains("'employee.work_schedule_changed'"));
    });

    test('database approval requires complete employee, schedule, and history evidence before cleanup', () {
      final itemsComplete = sourceSection(
        migration,
        'CREATE FUNCTION hr.employee_shift_request_apply_items_complete(',
        'REVOKE ALL ON FUNCTION hr.employee_shift_request_apply_items_complete(uuid,uuid)',
      );
      final completed = sourceSection(
        migration,
        'CREATE FUNCTION hr.employee_shift_request_apply_completed(',
        'REVOKE ALL ON FUNCTION hr.employee_shift_request_apply_completed(uuid,uuid)',
      );
      final markComplete = sourceSection(
        migration,
        'CREATE FUNCTION hr.complete_employee_shift_request_apply(',
        'REVOKE ALL ON FUNCTION hr.complete_employee_shift_request_apply(uuid,uuid)',
      );
      final requestGuard = sourceSection(
        migration,
        'CREATE OR REPLACE FUNCTION hr.guard_employee_shift_request()',
        'REVOKE ALL ON FUNCTION hr.guard_employee_shift_request()',
      );
      final consumedGuard = sourceSection(
        migration,
        'CREATE FUNCTION hr.guard_employee_shift_request_apply_context_consumed()',
        'REVOKE ALL ON FUNCTION hr.guard_employee_shift_request_apply_context_consumed()',
      );
      final endApply = sourceSection(
        migration,
        'CREATE FUNCTION hr.end_employee_shift_request_apply(',
        'REVOKE ALL ON FUNCTION hr.end_employee_shift_request_apply(uuid,uuid)',
      );
      final decide = sourceSection(
        requests,
        'Future<Map<String, dynamic>> decide({',
        'Future<Map<String, dynamic>> _updateApprovalStatus(',
      );

      expect(itemsComplete, contains('employee_updated'));
      expect(itemsComplete, contains('schedule_inserted'));
      expect(itemsComplete, contains('history_inserted'));
      expect(itemsComplete, contains('CASE WHEN r.peer_employee_id IS NULL THEN 1 ELSE 2 END'));
      expect(migration, contains('SET employee_updated=true'));
      expect(migration, contains('SET schedule_inserted=true'));
      expect(migration, contains('SET history_inserted=true'));
      expect(completed, contains('c.completed_at IS NOT NULL'));
      expect(completed, contains('c.transaction_id=txid_current()'));
      expect(completed, contains('c.backend_pid=pg_backend_pid()'));
      expect(markComplete, contains('SET completed_at=clock_timestamp()'));
      expect(markComplete, contains('hr.employee_shift_request_apply_items_complete(p_company,p_request)'));
      expect(requestGuard, contains("NEW.status<>'approved' OR"));
      expect(requestGuard, contains('hr.employee_shift_request_apply_completed(NEW.company_id,NEW.id)'));
      expect(consumedGuard, contains('shift request apply context not consumed'));
      expect(migration, contains('DEFERRABLE INITIALLY DEFERRED'));
      expect(endApply, contains("r.status='approved'"));
      expect(endApply, contains('c.completed_at IS NOT NULL'));
      final markAt = decide.indexOf('SELECT hr.complete_employee_shift_request_apply(');
      final approvedAt = decide.indexOf("'approved', completedCount");
      final endAt = decide.indexOf('SELECT hr.end_employee_shift_request_apply(');
      expect(markAt, greaterThanOrEqualTo(0));
      expect(approvedAt, greaterThan(markAt));
      expect(endAt, greaterThan(approvedAt));
      expect(markComplete, contains('RETURN FOUND'));
      expect(migration, contains("AND r.status='approved'"));
    });

    test('successful final approval writes request event and audit with receipt in transaction', () {
      final eventTrigger = sourceSection(
        foundationMigration,
        'CREATE FUNCTION hr.record_employee_shift_request_event()',
        'REVOKE ALL ON FUNCTION hr.record_employee_shift_request_event()',
      );
      final operationsApply = sourceSection(
        operations,
        'Future<Map<String, dynamic>> apply({',
        'static Future<void> acquireAuthorizationGate(',
      );

      expect(eventTrigger, contains("IF NEW.status='approved' THEN v_action:='approved'"));
      expect(eventTrigger, contains('INSERT INTO hr.employee_shift_request_event'));
      expect(eventTrigger, contains('INSERT INTO hr.audit_event'));
      expect(eventTrigger, contains("current_setting('hr.operation_id',true)"));
      expect(operationsApply, contains('final response = await mutate(transaction)'));
      expect(operationsApply, contains('UPDATE hr.operation_receipt SET response'));
      expect(operationsApply, contains('return pool.runTx(applyToTransaction)'));
    });
  });
}
