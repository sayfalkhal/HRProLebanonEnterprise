import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File('../db/migrations/149_recruitment_requests_approval.sql');
  final budgetMigration = File('../db/migrations/150_recruitment_budget_allocations.sql');
  final data = File('lib/src/data/recruitment_requests.dart');
  final handler = File('lib/src/infrastructure/recruitment_request.dart');

  test('all six migration function bodies use paired unique tags', () {
    final source = migration.readAsStringSync();
    for (final name in [
      'recruitment_any_approver_access',
      'recruitment_job_title_is_active',
      'guard_recruitment_event_presence',
      'guard_recruitment_headcount_reservation',
      'guard_recruitment_request_insert',
      'recruitment_reservation_access',
    ]) {
      expect(
        source,
        contains('SET search_path=pg_catalog,hr AS $' + name + r'$'),
        reason: name,
      );
      expect(source, contains(r'$' + name + r'$;'), reason: name);
    }
    expect(source, isNot(contains('AS $\n')));
  });

  test('approval uses one aggregate reservation with stable seat identity', () {
    final schema = migration.readAsStringSync();
    final service = data.readAsStringSync();

    expect(schema, contains('reservation_id uuid PRIMARY KEY'));
    expect(schema, contains('UNIQUE(company_id,request_id)'));
    expect(schema, contains('approved_quantity integer NOT NULL'));
    expect(schema, contains('(reservation_id,seat_ordinal)'));
    expect(schema, isNot(contains('seat_ordinal integer NOT NULL')));
    expect(service, contains('_checkReservationCapacity('));
    expect(service, contains('_createReservation('));
    expect(service, contains('approved_quantity-released_quantity'));
    expect(service, isNot(contains('for (var ordinal')));
    expect(service, contains("SET released_quantity=approved_quantity-occupied_quantity"));
    expect(service, contains("'released_unfilled_headcount': reservations.single[3]"));
    expect(service, contains("'headcount_reservation_released'"));
  });

  test('budget allocations are exact, bounded, and line-scoped', () {
    final schema = budgetMigration.readAsStringSync();
    final service = data.readAsStringSync();
    final api = handler.readAsStringSync();

    expect(schema, contains('first_seat_ordinal integer NOT NULL'));
    expect(schema, contains('last_seat_ordinal integer NOT NULL'));
    expect(schema, contains('amount_per_seat numeric NOT NULL'));
    expect(schema, contains('scale(amount_per_seat)<=4'));
    expect(schema, contains('amount_per_seat<10000000000000000'));
    expect(schema, contains('recruitment_budget_allocation_presence'));
    expect(schema, contains('recruitment_staffing_plan_line_budget'));
    expect(service, contains('_createBudgetAllocationRanges('));
    expect(service, contains('budget_allocation_ranges'));
    expect(service, contains('released_unfilled_budget_amount'));
    expect(api, contains('first_seat_ordinal'));
    expect(api, contains('last_seat_ordinal'));
    expect(api, contains('amount_per_seat'));
    expect(api, contains('parts.first.length > 16'));
    expect(api, contains('parts[1].length > 4'));
    expect(service, isNot(contains('for (var ordinal')));
    expect(service, isNot(contains('remaining_budget')));
  });

  test('migration153 blocks direct close with unresolved unoccupied paths', () {
    final schema = File('../db/migrations/153_recruitment_offers_actual_start.sql')
        .readAsStringSync();
    const functionStart =
        'CREATE FUNCTION hr.guard_recruitment_request_close_open_path()';
    const revoke =
        'REVOKE ALL ON FUNCTION hr.guard_recruitment_request_close_open_path() FROM PUBLIC;';
    const triggerStart =
        'CREATE TRIGGER recruitment_request_close_open_path_guard';
    const triggerEnd =
        'FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_request_close_open_path();';

    final functionAt = schema.indexOf(functionStart);
    final revokeAt = schema.indexOf(revoke, functionAt);
    final triggerAt = schema.indexOf(triggerStart, revokeAt);
    final triggerEndAt = schema.indexOf(triggerEnd, triggerAt);
    expect(functionAt, isNonNegative);
    expect(revokeAt, greaterThan(functionAt));
    expect(triggerAt, greaterThan(revokeAt));
    expect(triggerEndAt, greaterThan(triggerAt));

    final guard = schema.substring(functionAt, revokeAt);
    final trigger = schema.substring(triggerAt, triggerEndAt + triggerEnd.length);
    final closedTransition =
        guard.indexOf("OLD.status IS DISTINCT FROM NEW.status AND NEW.status='closed'");
    final unresolvedPath =
        guard.indexOf('hr.recruitment_unresolved_seat_path_exists(', closedTransition);
    final deny = guard.indexOf(
      "RAISE EXCEPTION 'request close blocked by unresolved unoccupied seat path'",
      unresolvedPath,
    );
    expect(closedTransition, isNonNegative);
    expect(unresolvedPath, greaterThan(closedTransition));
    expect(deny, greaterThan(unresolvedPath));
    expect(
      guard,
      contains('NEW.company_id,NEW.id) IS DISTINCT FROM false'),
    );
    expect(trigger, contains('BEFORE UPDATE ON hr.recruitment_request'));
  });


  test('migration150 denies reservation deletion and guards draft range precision', () {
    final schema = budgetMigration.readAsStringSync();

    expect(schema, contains('recruitment_headcount_reservation_no_delete'));
    expect(schema, contains('prevent_recruitment_headcount_reservation_delete'));
    expect(schema, contains(r"jsonb_typeof(item->'amount_per_seat')<>'string'"));
    expect(schema, contains(r"scale((item->>'amount_per_seat')::numeric)>4"));
    expect(schema, contains(r"(item->>'amount_per_seat')::numeric>=10000000000000000"));
    expect(schema, contains(r"(item->>'amount_per_seat') !~ '^(0|[1-9][0-9]{0,15})(\.[0-9]{1,4})?$'"));
  });

  test('line selection, scoped metadata, receipt, and capabilities match API contract', () {
    final schema = migration.readAsStringSync();
    final service = data.readAsStringSync();
    final api = handler.readAsStringSync();

    expect(api, contains("'staffing_plan_line_id'"));
    expect(service, contains('recruitment_staffing_plan_line_department'));
    expect(service, contains('recruitment_staffing_line_display'));
    expect(schema, contains("p.status='draft' AND p.archived_at IS NULL"));
    expect(service, contains("'headcount_reservation': reservations.isEmpty"));
    expect(service, contains("'reservation_id': reservations.single[0]"));
    expect(service, contains("'approved_headcount': reservations.single[2]"));
    expect(service, contains("'released_unfilled_headcount': reservations.single[3]"));
    expect(service, contains("'can_approve_headcount_exception'"));
    expect(service, contains("'can_approve_budget_exception'"));
    expect(service, contains("'can_create': canCreate"));
    expect(service, isNot(contains('remaining_capacity')));
    expect(service, isNot(contains('remaining_budget')));
  });
}
