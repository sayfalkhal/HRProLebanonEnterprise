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
  final requests =
      File('lib/src/data/recruitment_requests.dart').readAsStringSync();
  final route =
      File('lib/src/infrastructure/recruitment_request.dart').readAsStringSync();
  final operations =
      File('lib/src/application/idempotent_operations.dart').readAsStringSync();
  final offers =
      File('lib/src/data/recruitment_offers.dart').readAsStringSync();
  final migration149 =
      File('../db/migrations/149_recruitment_requests_approval.sql')
          .readAsStringSync();
  final migration150 =
      File('../db/migrations/150_recruitment_budget_allocations.sql')
          .readAsStringSync();
  final migration153 =
      File('../db/migrations/153_recruitment_offers_actual_start.sql')
          .readAsStringSync();

  final close = _section(
    requests,
    'Future<Map<String, dynamic>> closeOrCancel({',
    'Future<Map<String, dynamic>> approvalPolicy({',
  );
  final capabilities = _section(
    requests,
    'Future<Map<String, bool>> _capabilities(',
    'Future<Map<String, dynamic>?> _currentStage(',
  );
  final lockedRequest = _section(
    requests,
    'Future<Map<String, dynamic>?> _lockedRequest(',
    'Future<void> _requireStaffingPlanLine(',
  );
  final openPath = _section(
    migration153,
    'CREATE FUNCTION hr.recruitment_unresolved_seat_path_exists(',
    'REVOKE ALL ON FUNCTION hr.recruitment_unresolved_seat_path_exists',
  );
  final reservationGuard = _section(
    migration153,
    'CREATE OR REPLACE FUNCTION hr.guard_recruitment_headcount_reservation()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_headcount_reservation()',
  );
  final rangeGuard = _section(
    migration153,
    'CREATE OR REPLACE FUNCTION hr.guard_recruitment_budget_allocation_range()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_range()',
  );
  final budgetGuard = _section(
    migration153,
    'CREATE OR REPLACE FUNCTION hr.guard_recruitment_budget_reservation_update()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_reservation_update()',
  );
  final closeSettlementGuard = _section(
    migration150,
    'CREATE FUNCTION hr.guard_recruitment_budget_allocation_presence()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_presence()',
  );
  final requestUpdateGuard = _section(
    migration149,
    'CREATE FUNCTION hr.guard_recruitment_request_update()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_request_update()',
  );
  final eventPresenceGuard = _section(
    migration149,
    'CREATE FUNCTION hr.guard_recruitment_event_presence()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_event_presence()',
  );
  final handler = _section(
    route,
    'Future<bool> handle(HttpRequest request) async {',
    'Map<String, dynamic> _createFields(',
  );
  final closeRoute = _section(
    handler,
    "if (id != null &&\n          (action == 'close' || action == 'cancel')",
    "jsonReply(request.response, 405, {'error': 'method_not_allowed'});",
  );
  final closeError = _section(
    handler,
    '} on RecruitmentRequestCloseBlocked {',
    '} on OperationConflict {',
  );
  final actualStart = _section(
    offers,
    'Future<Map<String, dynamic>> confirmActualStart({',
    'Future<List<String>?> _requestBranches(',
  );

  group('F09 close acceptance/security source contract (NOT RUN)', () {
    test('close is final, versioned, scoped, and remains distinct from cancel', () {
      expect(close, contains("action == 'close' ? 'closed' : 'cancelled'"));
      expect(close, contains("action == 'close' ? 'request_closed' : 'request_cancelled'"));
      expect(close, contains("before['status'] != 'approved'"));
      expect(close, contains('version >= 2147483647'));
      expect(close, contains("permission: 'recruitment.request.manage'"));
      expect(close, contains("scopePermissions: const ['recruitment.request.manage']"));
      expect(close, contains(
        "resolveScopeBranches: (tx) => _requestBranch(\n        tx, company, request, 'recruitment.request.manage'",
      ));
      expect(close, contains("action == 'close' &&"));
      expect(close, contains("action == 'cancel' || action == 'close'"));
      expect(close, contains("canonicalInput: jsonEncode(["));
      expect(close, contains("'recruitment_request.' + action"));
    });

    test('request row lock is company-scoped and precedes close blockers and writes', () {
      expect(lockedRequest, contains(
        'WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)',
      ));
      expect(lockedRequest, contains('FOR UPDATE'));
      _expectBefore(
        close,
        'final before = await _lockedRequest(tx, company, request);',
        'if (action == \'close\'',
      );
      _expectBefore(
        close,
        'if (action == \'close\'',
        'UPDATE hr.recruitment_request SET status=@status',
      );
      _expectBefore(
        close,
        'UPDATE hr.recruitment_request SET status=@status',
        'UPDATE hr.recruitment_budget_allocation_range a',
      );
      _expectBefore(
        actualStart,
        'FROM hr.recruitment_request',
        'FOR UPDATE OF o,h',
      );
      expect(actualStart, contains(
        'WHERE company_id=CAST(@company AS uuid)\n            AND id=CAST(@request AS uuid)\n          FOR UPDATE',
      ));
    });

    test('open assignment paths block close before mutation and fail closed', () {
      final closeCapability = _section(
        capabilities,
        'final closeBlockedByOpenAssignment = status == \'approved\' && manage',
        'final seniorStep = stage?[',
      );
      expect(closeCapability, contains('? await _hasOpenUnoccupiedSeatPath('));
      expect(closeCapability, contains(
        "'can_close': status == 'approved' && manage && !closeBlockedByOpenAssignment",
      ));
      expect(closeCapability, contains(
        "'close_blocked_by_open_assignment': closeBlockedByOpenAssignment",
      ));
      expect(close, contains('await _hasOpenUnoccupiedSeatPath(tx, company, request)'));
      expect(close, contains('throw const RecruitmentRequestCloseBlocked();'));
      expect(openPath, contains(
        "hr.recruitment_request_has_access(\n      p_company,p_request,'recruitment.request.manage')",
      ));
      expect(openPath, contains('WHERE company_id=p_company AND request_id=p_request'));
      expect(openPath, contains('AND NOT (i.seat_ordinal=ANY($4))'));
      expect(openPath, contains("i.status=''consumed''"));
      expect(openPath, contains("i.status=''issued'' AND i.expires_at>now()"));
      expect(openPath, contains("o.status NOT IN (''rejected'',''expired'',''withdrawn'')"));
      expect(openPath, contains('IF NOT FOUND THEN\n    RETURN true;'));
      expect(openPath, contains('RETURN COALESCE(unresolved,true);'));
      expect(closeError, contains('409'));
      expect(closeError, contains(
        "'error': 'recruitment_request_close_blocked_by_open_assignment'",
      ));
      _expectBefore(
        closeError,
        'on RecruitmentRequestCloseBlocked',
        "jsonReply(request.response, 409",
      );
      _expectBefore(
        close,
        'throw const RecruitmentRequestCloseBlocked();',
        'UPDATE hr.recruitment_request SET status=@status',
      );
    });

    test('zero, partial, and full occupancy release only unoccupied amounts', () {
      expect(close, contains(
        'SET released_quantity=(a.last_seat_ordinal-a.first_seat_ordinal+1)',
      ));
      expect(close, contains(
        'hr.recruitment_occupied_seat_count(\n'
        '                     a.company_id,a.reservation_id,\n'
        '                     a.first_seat_ordinal,a.last_seat_ordinal)',
      ));
      expect(close, contains(
        'SET released_quantity=r.approved_quantity-r.occupied_quantity',
      ));
      expect(close, contains(
        'WHERE r.released_quantity<r.approved_quantity-r.occupied_quantity',
      ));
      expect(close, contains(
        'SELECT sum(a.released_quantity*a.amount_per_seat)',
      ));
      expect(close, contains('if (released.isNotEmpty)'));
      expect(close, contains("result['released_unfilled_headcount']"));
      expect(close, contains("result['released_unfilled_budget_amount']"));
      expect(close, isNot(contains('DELETE FROM')));
      expect(reservationGuard, contains(
        'NEW.released_quantity<>\n            NEW.approved_quantity-NEW.occupied_quantity',
      ));
      expect(rangeGuard, contains(
        'NEW.released_quantity<>\n'
        '            (NEW.last_seat_ordinal-NEW.first_seat_ordinal+1)-occupied_in_range',
      ));
      expect(rangeGuard, contains(
        'NEW.amount_per_seat IS DISTINCT FROM OLD.amount_per_seat',
      ));
      expect(budgetGuard, contains(
        'sum(a.released_quantity*a.amount_per_seat)',
      ));
      expect(budgetGuard, contains('NEW.released_budget_amount<>allocated_released'));
    });

    test('closed request database guard requires complete headcount and budget settlement', () {
      expect(closeSettlementGuard, contains("IF NEW.status='closed' THEN"));
      expect(closeSettlementGuard, contains(
        'reservation_row.released_quantity <>\n'
        '        reservation_row.approved_quantity-reservation_row.occupied_quantity',
      ));
      expect(closeSettlementGuard, contains(
        'a.released_quantity <>\n'
        '          (a.last_seat_ordinal-a.first_seat_ordinal+1)-COALESCE((',
      ));
      expect(closeSettlementGuard, contains(
        'ord BETWEEN a.first_seat_ordinal AND a.last_seat_ordinal',
      ));
      expect(closeSettlementGuard, contains(
        'sum(a.released_quantity*a.amount_per_seat)',
      ));
      expect(closeSettlementGuard, contains(
        'reservation_row.released_budget_amount<>allocated_released',
      ));
      expect(migration150, contains(
        'CREATE CONSTRAINT TRIGGER recruitment_budget_allocation_presence\n'
        '  AFTER INSERT OR UPDATE ON hr.recruitment_request\n'
        '  DEFERRABLE INITIALLY DEFERRED',
      ));
    });

    test('release audit precedes final close event at the next version', () {
      _expectBefore(
        close,
        'if (released.isNotEmpty)',
        "type: 'headcount_reservation_released'",
      );
      _expectBefore(
        close,
        "type: 'headcount_reservation_released'",
        'type: eventType',
      );
      expect(close, contains('version: version + 1'));
      expect(close, contains("type: eventType"));
      expect(close, contains("from: 'approved'"));
      expect(close, contains('to: status'));
      expect(close, contains('actor: actor'));
      expect(close, contains('operation: operation'));
      expect(requestUpdateGuard, contains("NEW.status IN ('cancelled','closed')"));
      expect(eventPresenceGuard, contains("e.event_type='headcount_reservation_released'"));
      expect(eventPresenceGuard, contains('e.version=NEW.version'));
      expect(eventPresenceGuard, contains('e.actor_id=NEW.last_changed_by'));
      expect(eventPresenceGuard, contains('e.operation_id=NEW.last_operation'));
      expect(eventPresenceGuard, contains('e.to_status=NEW.status'));
    });

    test('release and close are inside the idempotent transaction', () {
      expect(close, contains('return operations.apply('));
      expect(operations, contains('final response = await mutate(transaction);'));
      expect(operations, contains(
        'UPDATE hr.operation_receipt SET response=CAST(@response AS jsonb)',
      ));
      expect(operations, contains('return pool.runTx(applyToTransaction);'));
      _expectBefore(
        operations,
        'final response = await mutate(transaction);',
        'UPDATE hr.operation_receipt SET response=CAST(@response AS jsonb)',
      );
      _expectBefore(
        close,
        'UPDATE hr.recruitment_budget_allocation_range a',
        "type: eventType",
      );
    });
  });
}

/*
 * Independent close acceptance matrix, mapped to #720@7506938888 and W4
 * #733@9fd557009c48a5c5b2a717a99c9e8781a4196ff3:
 * - zero occupied: all reserved ordinals and explicit ranges are released;
 * - partial occupied: only unoccupied ordinals/range quantities are released;
 * - fully occupied: zero release update/event, occupied ledger remains;
 * - open invitation/offer on an unoccupied ordinal blocks without partial writes;
 * - request-first lock serializes against F12 actual-start;
 * - release, close, audit and idempotent receipt are transactional and scoped.
 * Source assertions are written only. Tests remain NOT RUN.
 */
