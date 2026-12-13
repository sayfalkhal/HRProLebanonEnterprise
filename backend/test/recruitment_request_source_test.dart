import 'dart:io';

import 'package:test/test.dart';

void _expectBefore(String source, String before, String after) {
  final first = source.indexOf(before);
  final last = source.indexOf(after, first + before.length);
  expect(first, isNonNegative, reason: 'missing source token: $before');
  expect(last, greaterThan(first), reason: '$after must follow $before');
}

String _section(String source, String start, String end) {
  final first = source.indexOf(start);
  expect(first, isNonNegative, reason: 'missing source start: $start');
  final last = source.indexOf(end, first + start.length);
  expect(last, greaterThan(first), reason: 'missing source boundary: $end');
  return source.substring(first, last);
}

void main() {
  final requests = File('lib/src/data/recruitment_requests.dart').readAsStringSync();
  final route = File('lib/src/infrastructure/recruitment_request.dart')
      .readAsStringSync();
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();
  final operations =
      File('lib/src/application/idempotent_operations.dart').readAsStringSync();
  final migration =
      File('../db/migrations/149_recruitment_requests_approval.sql')
          .readAsStringSync();
  final budgetMigration =
      File('../db/migrations/150_recruitment_budget_allocations.sql')
          .readAsStringSync();
  final seatLedgerMigration =
      File('../db/migrations/153_recruitment_offers_actual_start.sql')
          .readAsStringSync();
  final offers = File('lib/src/data/recruitment_offers.dart').readAsStringSync();
  final actualStart = _section(
    offers,
    'Future<Map<String, dynamic>> confirmActualStart({',
    'Future<List<String>?> _requestBranches(',
  );
  final actualStartSeatGuard = _section(
    seatLedgerMigration,
    'CREATE FUNCTION hr.guard_recruitment_headcount_reservation_seat()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_headcount_reservation_seat()',
  );

  final list = _section(
    requests,
    'Future<Map<String, dynamic>> list({',
    'Future<Map<String, dynamic>> detail({',
  );
  final create = _section(
    requests,
    'Future<Map<String, dynamic>> create({',
    'Future<Map<String, dynamic>> updateDraft({',
  );
  final updateDraft = _section(
    requests,
    'Future<Map<String, dynamic>> updateDraft({',
    'Future<Map<String, dynamic>> submit({',
  );
  final submit = _section(
    requests,
    'Future<Map<String, dynamic>> submit({',
    'Future<Map<String, dynamic>> decide({',
  );
  final decide = _section(
    requests,
    'Future<Map<String, dynamic>> decide({',
    'Future<Map<String, dynamic>> closeOrCancel({',
  );
  final closeOrCancel = _section(
    requests,
    'Future<Map<String, dynamic>> closeOrCancel({',
    'Future<Map<String, dynamic>> approvalPolicy({',
  );
  final capabilities = _section(
    requests,
    'Future<Map<String, bool>> _capabilities(',
    'Future<Map<String, dynamic>> _currentStage(',
  );
  final requestRow = _section(
    requests,
    'Future<Map<String, dynamic>?> _requestRow(',
    'Future<Map<String, dynamic>?> _lockedRequest(',
  );
  final currentStage = _section(
    requests,
    'Future<Map<String, dynamic>> _currentStage(',
    'Future<Map<String, dynamic>?> _currentStageIn(',
  );
  final currentStageIn = _section(
    requests,
    'Future<Map<String, dynamic>?> _currentStageIn(',
    'Future<bool> _isFinalStage(',
  );
  final requestBranch = _section(
    requests,
    'Future<List<String>?> _requestBranch(',
    'Future<Map<String, dynamic>?> _requestRow(',
  );
  final eventWriter = _section(
    requests,
    'Future<void> _event(',
    'Future<void> _setActor(',
  );
  final createReservation = _section(
    requests,
    'Future<String> _createReservation(',
    'Future<void> _requireActiveTitle(',
  );
  final reservationCapacity = _section(
    requests,
    'Future<void> _checkReservationCapacity(',
    'List<Map<String, dynamic>> _allocationRanges(',
  );
  final updateBudgetRanges = _section(
    requests,
    'Future<void> _createBudgetAllocationRanges(',
    'Future<void> _requireActiveTitle(',
  );

  final handler = _section(
    route,
    'Future<bool> handle(HttpRequest request) async {',
    'Map<String, dynamic> _createFields(',
  );
  final decisionRoute = _section(
    handler,
    "if (id != null && action == 'decision' && request.method == 'POST')",
    "if (id != null &&\n          (action == 'close' || action == 'cancel')",
  );
  final closeRoute = _section(
    handler,
    "if (id != null &&\n          (action == 'close' || action == 'cancel')",
    "jsonReply(request.response, 405, {'error': 'method_not_allowed'});",
  );
  final createFields = _section(
    route,
    'Map<String, dynamic> _createFields(',
    'Map<String, dynamic> _editFields(',
  );
  final editFields = _section(
    route,
    'Map<String, dynamic> _editFields(',
    'List<Map<String, dynamic>> _budgetAllocationRanges(',
  );
  final allocationRangeValidation = _section(
    route,
    'List<Map<String, dynamic>> _budgetAllocationRanges(',
    'int _decimalScale(',
  );
  final amountValidation = _section(
    route,
    'String? _amount(',
    'String? _currency(',
  );
  final decisionFields = _section(
    route,
    'Map<String, dynamic> _decisionFields(',
    'Map<String, dynamic> _reasonFields(',
  );
  final policyFields = _section(
    route,
    'List<Map<String, dynamic>> _policyFields(',
    'Map<String, dynamic> _listQuery(',
  );

  final allocationInputGuard = _section(
    budgetMigration,
    'CREATE FUNCTION hr.guard_recruitment_budget_allocation_input()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_input()',
  );
  final allocationRangeGuard = _section(
    budgetMigration,
    'CREATE FUNCTION hr.guard_recruitment_budget_allocation_range()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_range()',
  );
  final allocationPresenceGuard = _section(
    budgetMigration,
    'CREATE FUNCTION hr.guard_recruitment_budget_allocation_presence()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_presence()',
  );
  final budgetReservationGuard = _section(
    budgetMigration,
    'CREATE FUNCTION hr.guard_recruitment_budget_reservation_update()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_reservation_update()',
  );
  final effectiveAllocationRangeGuard = _section(
    seatLedgerMigration,
    'CREATE OR REPLACE FUNCTION hr.guard_recruitment_budget_allocation_range()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_range() FROM PUBLIC;',
  );
  final effectiveRecruitmentScopeAccess = _section(
    seatLedgerMigration,
    'CREATE OR REPLACE FUNCTION hr.recruitment_scope_access(',
    'REVOKE ALL ON FUNCTION hr.recruitment_scope_access(uuid,uuid,text) FROM PUBLIC;',
  );
  final effectiveReservationGuard = _section(
    seatLedgerMigration,
    'CREATE OR REPLACE FUNCTION hr.guard_recruitment_budget_reservation_update()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_reservation_update() FROM PUBLIC;',
  );
  final unresolvedSeatPathGuard = _section(
    seatLedgerMigration,
    'CREATE FUNCTION hr.recruitment_unresolved_seat_path_exists(',
    'REVOKE ALL ON FUNCTION hr.recruitment_unresolved_seat_path_exists(uuid,uuid) FROM PUBLIC;',
  );
  final requestAccessFunction = _section(
    migration,
    'CREATE FUNCTION hr.recruitment_request_has_access(',
    'REVOKE ALL ON FUNCTION hr.recruitment_request_has_access(uuid,uuid,text) FROM PUBLIC;',
  );
  final requestBranchScopeFunction = _section(
    migration,
    'CREATE FUNCTION hr.recruitment_request_branch_scope(',
    'REVOKE ALL ON FUNCTION hr.recruitment_request_branch_scope(uuid,uuid,text) FROM PUBLIC;',
  );
  final requestCreatePolicy = _section(
    migration,
    'CREATE POLICY recruitment_request_create ON hr.recruitment_request',
    'CREATE POLICY recruitment_request_change ON hr.recruitment_request',
  );
  final requestChangePolicy = _section(
    migration,
    'CREATE POLICY recruitment_request_change ON hr.recruitment_request',
    'CREATE FUNCTION hr.recruitment_reservation_access(',
  );
  final reservationReadPolicy = _section(
    migration,
    'CREATE POLICY recruitment_reservation_read ON hr.recruitment_headcount_reservation',
    'CREATE POLICY recruitment_reservation_insert ON hr.recruitment_headcount_reservation',
  );
  final reservationInsertPolicy = _section(
    migration,
    'CREATE POLICY recruitment_reservation_insert ON hr.recruitment_headcount_reservation',
    'CREATE POLICY recruitment_reservation_update ON hr.recruitment_headcount_reservation',
  );
  final reservationUpdatePolicy = _section(
    migration,
    'CREATE POLICY recruitment_reservation_update ON hr.recruitment_headcount_reservation',
    'CREATE POLICY recruitment_step_read ON hr.recruitment_approval_step',
  );
  final stepReadPolicy = _section(
    migration,
    'CREATE POLICY recruitment_step_read ON hr.recruitment_approval_step',
    'CREATE POLICY recruitment_step_insert ON hr.recruitment_approval_step',
  );
  final stepInsertPolicy = _section(
    migration,
    'CREATE POLICY recruitment_step_insert ON hr.recruitment_approval_step',
    'CREATE POLICY recruitment_step_decide ON hr.recruitment_approval_step',
  );
  final stepDecidePolicy = _section(
    migration,
    'CREATE POLICY recruitment_step_decide ON hr.recruitment_approval_step',
    'CREATE POLICY recruitment_event_read ON hr.recruitment_event',
  );
  final eventReadPolicy = _section(
    migration,
    'CREATE POLICY recruitment_event_read ON hr.recruitment_event',
    'CREATE POLICY recruitment_event_insert ON hr.recruitment_event',
  );
  final eventInsertPolicy = _section(
    migration,
    'CREATE POLICY recruitment_event_insert ON hr.recruitment_event',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_event_presence()',
  );
  final operationApply = _section(
    operations,
    'Future<Map<String, dynamic>> apply({',
    'static Future<void> acquireAuthorizationGate(',
  );

  final requestGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_recruitment_request_update()',
    'CREATE TRIGGER recruitment_request_update_guard',
  );
  final decisionGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_recruitment_approval_decision()',
    'CREATE TRIGGER recruitment_approval_decision_guard',
  );
  final eventPresenceGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_recruitment_event_presence()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_event_presence()',
  );
  final anyApproverFunction = _section(
    migration,
    'CREATE FUNCTION hr.recruitment_any_approver_access(',
    'REVOKE ALL ON FUNCTION hr.recruitment_any_approver_access(uuid,uuid) FROM PUBLIC;',
  );
  final activeTitleFunction = _section(
    migration,
    'CREATE FUNCTION hr.recruitment_job_title_is_active(',
    'REVOKE ALL ON FUNCTION hr.recruitment_job_title_is_active(uuid,uuid) FROM PUBLIC;',
  );

  group('F09 recruitment request source contract (NOT RUN)', () {
    test('request access is company and stored-branch scoped', () {
      expect(handler, contains('final token = bearerToken(request);'));
      expect(handler, contains('store.sessionUser(token)'));
      expect(list, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(list, contains(
        "hr.recruitment_request_has_access(\n            company_id,id,'recruitment.request.read')",
      ));
      expect(create, contains("scopePermissions: const ['recruitment.request.manage']"));
      expect(create, contains('hr.recruitment_department_branch('));
      expect(create, contains('if (rows.isEmpty) throw const OperationDenied();'));
      expect(requestBranch, contains('hr.recruitment_request_branch_scope('));
      expect(requestBranch, contains('if (rows.isEmpty) throw const OperationDenied();'));
      expect(
        migration,
        contains("CREATE POLICY recruitment_request_read ON hr.recruitment_request"),
      );
      expect(
        migration,
        contains("hr.recruitment_request_has_access(company_id,id,'recruitment.request.read')"),
      );
    });

    test('submission snapshots HR, inserted levels, then terminal senior review', () {
      expect(submit, contains("before['version'] != version"));
      expect(submit, contains("before['status'] != 'draft'"));
      final hrStep = submit.indexOf(
        "VALUES(CAST(@company AS uuid),CAST(@request AS uuid),1,'hr',",
      );
      final insertedStages = submit.indexOf('for (final row in extras)');
      final seniorStep = submit.indexOf(
        "VALUES(CAST(@company AS uuid),CAST(@request AS uuid),32,'senior',",
      );
      expect(hrStep, isNonNegative);
      expect(insertedStages, greaterThan(hrStep));
      expect(seniorStep, greaterThan(insertedStages));
      expect(currentStageIn, contains('AND decision IS NULL'));
      expect(currentStageIn, contains('ORDER BY step_number LIMIT 1'));
      expect(policyFields, contains('value.length > 30'));
      expect(policyFields, contains("{'hr','senior'}.contains(stage)"));
      expect(policyFields, contains('position < 2 || position > 31'));
      expect(policyFields, contains('!keys.add(stage)'));
      expect(policyFields, contains('!positions.add(position)'));
    });

    test('requester self-approval and out-of-order decisions are denied', () {
      expect(currentStage, contains("requestRow['created_by'] == actor"));
      expect(decide, contains("before['created_by'] == actor"));
      expect(decide, contains("current['step_number'] != stage['step_number']"));
      expect(decide, contains("current['permission'] != permission"));
      expect(decisionGuard, contains('r.created_by<>hr.actor_id()'));
      expect(decisionGuard, contains('prior.step_number<NEW.step_number'));
      expect(decisionGuard, contains('prior.decision IS NULL'));
      expect(decisionGuard, contains('approval step is not current or self approval is forbidden'));
    });

    test('exceptions require explicit stage, request, permission and reason', () {
      expect(decide, contains("permissions.add('recruitment_request.budget_exception.approve')"));
      expect(decide, contains("'recruitment_request.budget_exception.approve'"));
      expect(decide, contains('if ((!senior && (approveHeadcountException || approveBudgetException))'));
      expect(decide, contains("before['headcount_exception_requested'] != true"));
      expect(decide, contains("before['budget_exception_requested'] != true"));
      expect(decide, contains("decision == 'reject' &&"));
      expect(decide, contains('await _hasScopePermission('));
      expect(createFields, contains('required: headcountException'));
      expect(createFields, contains('required: budgetException'));
      expect(decisionFields, contains("!{'approve','reject'}.contains(decision)"));
      expect(
        decisionFields,
        contains("required: decision == 'reject' ||"),
      );
      expect(decisionFields, contains('body[\'approve_headcount_exception\'] == true'));
      expect(decisionFields, contains('body[\'approve_budget_exception\'] == true'));
      expect(
        migration,
        contains("hr.recruitment_scope_access(\n            NEW.company_id,NEW.branch_id,'recruitment_request.budget_exception.approve')"),
      );
      expect(migration, contains('headcount exception requires explicit senior approval'));
      expect(migration, contains('budget exception requires explicit special approval'));
    });

    test('version and audit records are actor and operation bound', () {
      for (final mutation in [create, updateDraft, submit, decide, closeOrCancel]) {
        expect(mutation, contains('operations.apply('));
        expect(mutation, contains('canonicalInput:'));
      }
      expect(updateDraft, contains('final before = await _lockedRequest('));
      expect(updateDraft, contains("before['version'] != version"));
      expect(updateDraft, contains("before['status'] != 'draft'"));
      expect(
        requestGuard,
        contains('NEW.version<>OLD.version+1'),
      );
      expect(requestGuard, contains('NEW.last_changed_by IS DISTINCT FROM hr.actor_id()'));
      expect(requestGuard, contains('NEW.last_operation IS DISTINCT FROM NULLIF(current_setting'));
      expect(eventWriter, contains(
        'company_id,request_id,version,event_type,from_status,to_status,',
      ));
      expect(eventWriter, contains('actor_id,operation_id,details'));
      expect(eventPresenceGuard, contains('e.version=NEW.version'));
      expect(eventPresenceGuard, contains('e.actor_id=NEW.last_changed_by'));
      expect(eventPresenceGuard, contains('e.operation_id=NEW.last_operation'));
      expect(eventPresenceGuard, contains('e.to_status=NEW.status'));
      expect(migration, contains('recruitment audit events are append only'));
      expect(migration, contains('CREATE CONSTRAINT TRIGGER recruitment_request_event_presence'));
    });

    test('all six repaired migration functions use paired named delimiters', () {
      for (final delimiter in [
        'recruitment_any_approver_access',
        'recruitment_job_title_is_active',
        'guard_recruitment_event_presence',
        'guard_recruitment_headcount_reservation',
        'guard_recruitment_request_insert',
        'recruitment_reservation_access',
      ]) {
        expect(migration, contains(r'AS $' + delimiter + r'$'));
        expect(migration, contains('\n' + r'$' + delimiter + r'$;'));
      }
      expect(anyApproverFunction, contains(r'AS $recruitment_any_approver_access$'));
      expect(activeTitleFunction, contains(r'AS $recruitment_job_title_is_active$'));
      expect(eventPresenceGuard, contains(r'AS $guard_recruitment_event_presence$'));
    });

    test('final approval reservation writes one aggregate row per request', () {
      expect(createReservation, contains('INSERT INTO hr.recruitment_headcount_reservation('));
      expect(createReservation, contains('company_id,request_id,staffing_plan_line_id,approved_quantity'));
      expect(createReservation, contains('CAST(@line AS uuid),@quantity'));
      expect(createReservation, contains('RETURNING reservation_id::text'));
      expect(decide, contains('await _createReservation('));
      expect(createReservation, isNot(contains('for (')));
      expect(createReservation, isNot(contains('while (')));
      expect(createReservation, isNot(contains('generate_series')));
      expect(createReservation, isNot(contains('_createReservations')));
    });
  });
  group('F09 budget-exception and exact-allocation source contract (NOT RUN)', () {
    test('budget exception binds senior stage and special permission to actor', () {
      expect(decide, contains("final senior = current['stage_key'] == 'senior';"));
      expect(decide, contains("before['budget_exception_requested'] == true"));
      expect(decide, contains("senior && !approveBudgetException"));
      expect(decide, contains("'recruitment_request.budget_exception.approve'"));
      expect(decide, contains('throw const OperationDenied();'));
    });

    test('allocation input is exact and reservation identity cannot be deleted', () {
      expect(budgetMigration, contains("jsonb_typeof(item->'amount_per_seat')<>'string'"));
      expect(budgetMigration, contains('scale((item->>\'amount_per_seat\')::numeric)>4'));
      expect(budgetMigration, contains("(item->>'amount_per_seat')::numeric>=10000000000000000"));
      expect(budgetMigration, contains('recruitment_budget_allocation_range_guard'));
      expect(budgetMigration, contains('hr.prevent_recruitment_headcount_reservation_delete()'));
      expect(budgetMigration, contains('recruitment_headcount_reservation_no_delete'));
    });
  });
  group('F09 exact budget allocation and commitment source contract (NOT RUN)', () {
    test('explicit ranges cover every seat exactly once and sum without division', () {
      expect(allocationRangeValidation, contains('ranges.sort((a,b) =>'));
      expect(allocationRangeValidation, contains('first != nextOrdinal'));
      expect(allocationRangeValidation, contains('last < first'));
      expect(allocationRangeValidation, contains('last > headcount'));
      expect(allocationRangeValidation, contains('nextOrdinal != headcount + 1'));
      expect(allocationRangeValidation, contains('BigInt.from(last-first+1) * scaled(amount)'));
      expect(allocationRangeValidation, contains('if (allocated != scaled(total))'));
      expect(allocationRangeValidation, isNot(contains('total / headcount')));
      expect(allocationInputGuard, contains('first_ordinal<>next_ordinal'));
      expect(allocationInputGuard, contains('last_ordinal>NEW.requested_headcount'));
      expect(allocationInputGuard, contains('next_ordinal<>NEW.requested_headcount+1'));
      expect(allocationInputGuard, contains('total<>NEW.budget_amount'));
      expect(allocationInputGuard, contains('allocation ranges must cover each seat ordinal once'));
      expect(allocationInputGuard, contains('allocation ranges must cover all seats and exactly equal the request total'));
      expect(allocationPresenceGuard, contains('covered_quantity<>NEW.requested_headcount'));
      expect(allocationPresenceGuard, contains('allocated_total<>NEW.budget_amount'));
    });

    test('budget totals and per-seat amounts preserve precision bounds', () {
      expect(amountValidation, contains('parts.first.length > 16'));
      expect(amountValidation, contains('parts[1].length > 4'));
      expect(amountValidation, contains('return value;'));
      expect(budgetMigration, contains('scale(budget_amount)<=4'));
      expect(budgetMigration, contains('budget_amount<10000000000000000'));
      expect(budgetMigration, contains(r"scale((item->>'amount_per_seat')::numeric)>4"));
      expect(budgetMigration, contains("(item->>'amount_per_seat')::numeric>=10000000000000000"));
      expect(budgetMigration, contains('scale(amount_per_seat)<=4'));
      expect(budgetMigration, contains('amount_per_seat<10000000000000000'));
      expect(budgetMigration, isNot(contains('numeric(20,4)')));
    });

    test('final approval checks active budget on exact line and currency', () {
      expect(reservationCapacity, contains('hr.lock_recruitment_staffing_plan_line('));
      expect(reservationCapacity, contains('hr.recruitment_staffing_plan_line_budget('));
      expect(reservationCapacity, contains('budgetRows.single[1] != budgetCurrency'));
      expect(reservationCapacity, contains('a.staffing_plan_line_id=CAST(@line AS uuid)'));
      expect(reservationCapacity, contains('a.budget_currency=@currency'));
      expect(reservationCapacity, contains('a.last_seat_ordinal-a.first_seat_ordinal+1-a.released_quantity'));
      expect(reservationCapacity, contains('CAST(@budget AS numeric)+COALESCE(sum('));
      expect(reservationCapacity, contains('>CAST(@line_budget AS numeric)'));
      expect(reservationCapacity, contains('overrunRows.single.first == true && !allowBudgetException'));
      expect(decide, contains('await _checkReservationCapacity('));
      expect(decide, contains('allowBudgetException:'));
      expect(decide, contains("permissions.add('recruitment_request.budget_exception.approve')"));
      expect(decide, contains("'recruitment_request.budget_exception.approve'"));
      expect(decide, contains('senior && !approveBudgetException'));
    });

    test('cancel and close release only unoccupied allocations and audit the release', () {
      expect(closeOrCancel, contains("if (action == 'cancel' || action == 'close')"));
      expect(closeOrCancel, contains('UPDATE hr.recruitment_budget_allocation_range a'));
      expect(closeOrCancel, contains('hr.recruitment_occupied_seat_count('));
      expect(closeOrCancel, contains('released_quantity='));
      expect(closeOrCancel, contains('released_budget_amount='));
      expect(closeOrCancel, contains('headcount_reservation_released'));
      expect(allocationRangeGuard, contains('occupied_in_range'));
      expect(allocationRangeGuard, contains('cancellation releases only unoccupied range allocations'));
      expect(budgetReservationGuard, contains('allocated_released'));
      expect(budgetReservationGuard, contains('budget release must match cancelled unoccupied allocations'));
    });

    test('draft PATCH validates, persists and returns allocation ranges', () {
      expect(handler, contains("request.method == 'PATCH'"));
      expect(handler, contains('final fields = _editFields(await _body(request));'));
      expect(handler, contains('requests.updateDraft('));
      expect(editFields, contains('_budgetAllocationRanges('));
      expect(editFields, contains("'budget_allocation_ranges': allocations"));
      expect(updateDraft, contains('budget_allocation_ranges=CAST(@budget_ranges AS jsonb)'));
      expect(updateDraft, contains("'budget_ranges': jsonEncode(fields['budget_allocation_ranges'])"));
      expect(updateDraft, contains('RETURNING'));
      expect(updateDraft, contains('budget_allocation_ranges'));
    });

    test('effective F12 range guard permits only audited close or cancel release', () {
      expect(effectiveAllocationRangeGuard, contains('reservation_row.staffing_plan_line_id<>NEW.staffing_plan_line_id'));
      expect(effectiveAllocationRangeGuard, contains('reservation_row.budget_currency<>NEW.budget_currency'));
      expect(effectiveAllocationRangeGuard, contains('FROM hr.recruitment_headcount_reservation_seat s'));
      expect(effectiveAllocationRangeGuard, contains('s.seat_ordinal BETWEEN NEW.first_seat_ordinal AND NEW.last_seat_ordinal'));
      expect(effectiveAllocationRangeGuard, contains('NEW.released_quantity<>'));
      expect(effectiveAllocationRangeGuard, contains('(NEW.last_seat_ordinal-NEW.first_seat_ordinal+1)-occupied_in_range'));
      expect(effectiveAllocationRangeGuard, contains("request_row.status NOT IN ('cancelled','closed')"));
      expect(effectiveAllocationRangeGuard, contains("request_row.status='cancelled'"));
      expect(effectiveAllocationRangeGuard, contains("request_row.last_change_kind<>'cancel'"));
      expect(effectiveAllocationRangeGuard, contains("request_row.status='closed'"));
      expect(effectiveAllocationRangeGuard, contains("request_row.last_change_kind<>'close'"));
      expect(effectiveAllocationRangeGuard, contains('request_row.last_changed_by<>hr.actor_id()'));
      expect(effectiveAllocationRangeGuard, contains('request_row.last_operation<>'));
      expect(effectiveAllocationRangeGuard, contains('close/cancellation releases only unoccupied range allocations'));
      expect(effectiveAllocationRangeGuard, contains('budget allocation ranges are retained for audit'));
    });

    test('close blocks open assignment paths only on unoccupied seats', () {
      expect(closeOrCancel, contains("if (action == 'close' &&"));
      expect(closeOrCancel, contains('await _hasOpenUnoccupiedSeatPath(tx, company, request)'));
      expect(closeOrCancel, contains('throw const RecruitmentRequestCloseBlocked();'));
      expect(capabilities, contains("'can_close': status == 'approved' && manage && !closeBlockedByOpenAssignment"));
      expect(capabilities, contains("'close_blocked_by_open_assignment': closeBlockedByOpenAssignment"));
      expect(capabilities, contains('final closeBlockedByOpenAssignment = status == \'approved\' && manage'));
      expect(unresolvedSeatPathGuard, contains('NOT (i.seat_ordinal=ANY($4))'));
      expect(unresolvedSeatPathGuard, contains("i.status=''consumed''"));
      expect(unresolvedSeatPathGuard, contains("i.status=''issued'' AND i.expires_at>now()"));
      expect(unresolvedSeatPathGuard, contains("NOT (o.seat_ordinal=ANY($4))"));
      expect(unresolvedSeatPathGuard, contains("o.status NOT IN (''rejected'',''expired'',''withdrawn'')"));
      expect(closeOrCancel, contains('released_quantity=(a.last_seat_ordinal-a.first_seat_ordinal+1)'));
      expect(closeOrCancel, contains('hr.recruitment_occupied_seat_count('));
      expect(closeOrCancel, contains('a.released_quantity<'));
      _expectBefore(closeOrCancel, "type: 'headcount_reservation_released',", 'type: eventType,');
      expect(closeOrCancel, contains("final eventType = action == 'close' ? 'request_closed' : 'request_cancelled';"));
      expect(effectiveReservationGuard, contains("request_row.status NOT IN ('cancelled','closed')"));
      expect(effectiveReservationGuard, contains("request_row.status='closed'"));
      expect(effectiveReservationGuard, contains("request_row.last_change_kind<>'close'"));
      expect(effectiveReservationGuard, contains('NEW.released_quantity<>\\n            NEW.approved_quantity-NEW.occupied_quantity'));
      expect(effectiveReservationGuard, contains('NEW.released_budget_amount<>allocated_released'));
      expect(effectiveReservationGuard, contains('budget release must match closed/cancelled unoccupied allocations'));
    });
  });
  group('F09 detail/RLS/failure-path source contract (NOT RUN)', () {
    test('detail authorization scopes request and child reads', () {
      expect(detail, contains('_requestRow(tx, company, request)'));
      expect(detail, contains('if (requestRow == null) throw const OperationDenied();'));
      expect(requestRow, contains(
        'WHERE r.company_id=CAST(@company AS uuid) AND r.id=CAST(@request AS uuid)',
      ));
      for (final table in [
        'hr.recruitment_approval_step',
        'hr.recruitment_event',
        'hr.recruitment_headcount_reservation',
      ]) {
        expect(detail, contains('FROM ' + table));
      }
      for (final table in [
        'FROM hr.recruitment_approval_step',
        'FROM hr.recruitment_event',
        'FROM hr.recruitment_headcount_reservation',
      ]) {
        expect(detail, contains(
          table + '\n        WHERE company_id=CAST(@company AS uuid)\n          AND request_id=CAST(@request AS uuid)',
        ));
      }
      expect(migration, contains(
        "hr.recruitment_request_has_access(company_id,id,'recruitment.request.read')",
      ));
      expect(requestAccessFunction, contains('LANGUAGE sql STABLE SECURITY DEFINER'));
      expect(requestAccessFunction, contains(
        'hr.recruitment_scope_access(r.company_id,r.branch_id,p_permission)',
      ));
      expect(requestAccessFunction, contains('WHERE r.company_id=p_company AND r.id=p_request'));
      expect(requestAccessFunction, contains('),false)'));
      expect(requestBranchScopeFunction, contains('WHERE r.company_id=p_company AND r.id=p_request'));
      expect(requestBranchScopeFunction, contains(
        'hr.recruitment_scope_access(r.company_id,r.branch_id,p_permission)',
      ));
      expect(stepReadPolicy, contains(
        "hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.read')",
      ));
      expect(eventReadPolicy, contains(
        "hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.read')",
      ));
      expect(reservationReadPolicy, contains(
        'hr.recruitment_reservation_access(company_id,request_id)',
      ));
    });

    test('effective migration153 scope helper preserves F09 permission keys', () {
      for (final permission in [
        'recruitment.request.read',
        'recruitment.request.manage',
        'recruitment.approve.hr',
        'recruitment.approve.senior',
        'recruitment_request.budget_exception.approve',
      ]) {
        expect(effectiveRecruitmentScopeAccess, contains("'$permission'"));
      }
      expect(
        effectiveRecruitmentScopeAccess,
        contains(r"p_permission ~ '^recruitment[.]approve[.]inserted[.]"),
      );
      expect(
        effectiveRecruitmentScopeAccess,
        contains('hr.recruitment_any_approver_access'),
      );
    });

    test('request and child-row RLS reauthorize writes by company and scope', () {
      expect(requestCreatePolicy, contains('FOR INSERT WITH CHECK'));
      expect(requestCreatePolicy, contains('created_by=hr.actor_id()'));
      expect(requestCreatePolicy, contains("status='draft' AND version=1"));
      expect(requestCreatePolicy, contains(
        "hr.recruitment_scope_access(company_id,branch_id,'recruitment.request.manage')",
      ));
      expect(requestChangePolicy, contains('FOR UPDATE USING'));
      expect(requestChangePolicy, contains('WITH CHECK (last_changed_by=hr.actor_id()'));
      expect(requestChangePolicy, contains(
        "hr.recruitment_request_has_access(company_id,id,'recruitment.request.manage')",
      ));
      expect(stepInsertPolicy, contains(
        'FOR INSERT WITH CHECK (decision IS NULL',
      ));
      expect(stepInsertPolicy, contains(
        "hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage')",
      ));
      expect(stepDecidePolicy, contains(
        'FOR UPDATE USING (decision IS NULL',
      ));
      expect(stepDecidePolicy, contains(
        'decision IS NOT NULL AND actor_id=hr.actor_id()',
      ));
      expect(stepDecidePolicy, contains(
        'hr.recruitment_request_has_access(company_id,request_id,permission)',
      ));
      expect(eventInsertPolicy, contains('FOR INSERT WITH CHECK (actor_id=hr.actor_id()'));
      expect(eventInsertPolicy, contains('hr.recruitment_request_has_access(company_id,request_id'));
      expect(eventInsertPolicy, contains(
        "s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid",
      ));
      expect(reservationInsertPolicy, contains('FOR INSERT WITH CHECK'));
      expect(reservationInsertPolicy, contains(
        "hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage')",
      ));
      expect(reservationUpdatePolicy, contains(
        "FOR UPDATE USING (hr.recruitment_request_has_access(",
      ));
      expect(reservationUpdatePolicy, contains('WITH CHECK (hr.recruitment_request_has_access('));
    });

    test('decision and close/cancel reject unsupported operations before persistence', () {
      expect(decide, contains("if (!{'approve', 'reject'}.contains(decision))"));
      expect(decide, contains('reason.trim().length > 2000'));
      expect(decide, contains('A valid decision reason is required.'));
      expect(closeOrCancel, contains("if (!{'close', 'cancel'}.contains(action))"));
      expect(closeOrCancel, contains('A valid close or cancellation reason is required.'));
      _expectBefore(
        decide,
        "if (!{'approve', 'reject'}.contains(decision))",
        'final stage = await _currentStage(actor, company, request);',
      );
      _expectBefore(
        closeOrCancel,
        "if (!{'close', 'cancel'}.contains(action))",
        'return operations.apply(',
      );
    });

    test('decision and close/cancel enforce expected version before writes', () {
      expect(decide, contains("if (before['version'] != version ||"));
      expect(decide, contains("before['status'] != 'pending_approval'"));
      expect(closeOrCancel, contains(
        "if (before['version'] != version || before['status'] != 'approved')",
      ));
      expect(decisionRoute, contains('version: expectedVersion(request)'));
      expect(decisionRoute, contains('operation: operationId(request)'));
      expect(closeRoute, contains('version: expectedVersion(request)'));
      expect(closeRoute, contains('operation: operationId(request)'));
      _expectBefore(
        decide,
        "if (before['version'] != version ||",
        'UPDATE hr.recruitment_approval_step SET decision=@decision',
      );
      _expectBefore(
        decide,
        'await _checkReservationCapacity(',
        'await _event(',
      );
      _expectBefore(
        closeOrCancel,
        "if (before['version'] != version || before['status'] != 'approved')",
        'UPDATE hr.recruitment_request SET status=@status',
      );
      _expectBefore(
        closeOrCancel,
        'UPDATE hr.recruitment_request SET status=@status',
        'await _event(',
      );
      expect(decide, contains("canonicalInput: jsonEncode(["));
      expect(closeOrCancel, contains("canonicalInput: jsonEncode(["));
    });

    test('failed mutations cannot persist partial writes or success receipts', () {
      expect(operationApply, contains('return pool.runTx(applyToTransaction);'));
      expect(operationApply, contains('final response = await mutate(transaction);'));
      expect(operationApply, contains(
        'UPDATE hr.operation_receipt SET response=CAST(@response AS jsonb)',
      ));
      _expectBefore(
        operationApply,
        "if (allowed.single[0] != true) throw const OperationDenied();",
        'INSERT INTO hr.operation_receipt(',
      );
      _expectBefore(
        operationApply,
        'INSERT INTO hr.operation_receipt(',
        'final response = await mutate(transaction);',
      );
      _expectBefore(
        operationApply,
        'final response = await mutate(transaction);',
        'UPDATE hr.operation_receipt SET response=CAST(@response AS jsonb)',
      );
      _expectBefore(
        decide,
        "if (before['version'] != version ||",
        'await _event(',
      );
      _expectBefore(
        closeOrCancel,
        "if (before['version'] != version || before['status'] != 'approved')",
        'await _event(',
      );
      for (final mutation in [decide, closeOrCancel]) {
        expect(mutation, contains('throw const OperationConflict();'));
        expect(mutation, contains('await _event('));
      }
    });

  });

  group('F09/F12 reservation seat identity source contract (NOT RUN)', () {
    test('confirmed start converts the existing reservation seat exactly once', () {
      expect(actualStart, contains('operations.apply('));
      expect(actualStart, contains("canonicalInput: jsonEncode(["));
      expect(actualStart, contains("'recruitment_offer.confirm_actual_start'"));
      expect(actualStart, contains('resolveScopeBranches:'));
      expect(actualStart, contains('FOR UPDATE OF o,h'));
      expect(actualStart, contains("if (row[2]!='accepted' || row[3]!='approved')"));
      expect(actualStart, contains("SET status='actual_start_confirmed'"));
      expect(actualStart, contains('INSERT INTO hr.recruitment_offer_event('));
      expect(actualStart, contains("'actual_start_confirmed'"));
      expect(actualStart, contains('INSERT INTO hr.recruitment_headcount_reservation_seat('));
      expect(actualStart, contains("'reservation':result['reservation_id']"));
      expect(actualStart, contains("'seat':result['seat_ordinal']"));
      expect(actualStart, contains('SET occupied_quantity=occupied_quantity+1'));
      expect(actualStart, contains('array_append(occupied_seat_ordinals,@seat)'));
      expect(actualStart, contains('AND reservation_id=CAST(@reservation AS uuid)'));
      expect(actualStart, contains('AND NOT @seat=ANY(occupied_seat_ordinals)'));
      expect(actualStart, isNot(contains('INSERT INTO hr.recruitment_headcount_reservation(')));

      expect(seatLedgerMigration, contains(
        'PRIMARY KEY(company_id,reservation_id,seat_ordinal)',
      ));
      expect(seatLedgerMigration, contains('UNIQUE(company_id,offer_id)'));
      expect(seatLedgerMigration, contains('UNIQUE(company_id,employee_id)'));
      expect(actualStartSeatGuard, contains('offer_reservation IS DISTINCT FROM NEW.reservation_id'));
      expect(actualStartSeatGuard, contains('offer_seat IS DISTINCT FROM NEW.seat_ordinal'));
      expect(actualStartSeatGuard, contains('offer_employee IS DISTINCT FROM NEW.employee_id'));
    });

    test('actual-start audit, seat ledger, and occupied count share the idempotent transaction', () {
      expect(actualStart, contains('mutate: (tx) async {'));
      expect(actualStart, contains("canonicalInput: jsonEncode(["));
      expect(actualStart, contains('request,offer,version,employee,actualStartDate'));
      expect(actualStart, contains('await tx.execute('));
      _expectBefore(
        actualStart,
        "SET status='actual_start_confirmed'",
        'INSERT INTO hr.recruitment_offer_event(',
      );
      _expectBefore(
        actualStart,
        'INSERT INTO hr.recruitment_offer_event(',
        'INSERT INTO hr.recruitment_headcount_reservation_seat(',
      );
      _expectBefore(
        actualStart,
        'INSERT INTO hr.recruitment_headcount_reservation_seat(',
        'UPDATE hr.recruitment_headcount_reservation',
      );
      expect(actualStart, contains("'operation':operation"));
      expect(actualStart, contains('operation_id)'));
    });
  });

  group('F09 API registration source contract (NOT RUN)', () {
    test('recruitment request handler is reachable from the API dispatcher', () {
      expect(api, contains("import 'recruitment_request.dart';"));
      expect(api, contains('_recruitmentRequest = RecruitmentRequest('));
      expect(api, contains('!await _recruitmentRequest.handle(request) &&'));
    });
  });
}

/*
 * Static source assertions are mapped to F09 contracts through v1.8 and the
 * #733/#739 migration153 close/cancel settlement guard. All tests remain NOT RUN.
 */
