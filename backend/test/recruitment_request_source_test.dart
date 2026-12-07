import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File('../db/migrations/149_recruitment_requests_approval.sql');
  final data = File('lib/src/data/recruitment_requests.dart');

  test('migration functions use paired dollar delimiters', () {
    final source = migration.readAsStringSync();

    expect(
      source,
      contains(r'SET search_path=pg_catalog,hr AS $recruitment_any_approver_access$'),
    );
    expect(source, contains(r'$recruitment_any_approver_access$;'));
    expect(
      source,
      contains(r'SET search_path=pg_catalog,hr AS $recruitment_job_title_is_active$'),
    );
    expect(source, contains(r'$recruitment_job_title_is_active$;'));
    expect(
      source,
      contains(r'SET search_path=pg_catalog,hr AS $guard_recruitment_event_presence$'),
    );
    expect(source, contains(r'$guard_recruitment_event_presence$;'));
    expect(source, isNot(contains('AS $\n')));
  });

  test('seat identities are created only on final approval and released on cancel', () {
    final schema = migration.readAsStringSync();
    final service = data.readAsStringSync();

    expect(schema, contains('UNIQUE(company_id,request_id,seat_ordinal)'));
    expect(schema, contains('REFERENCES hr.staffing_plan_line(company_id,id)'));
    expect(schema, contains("state IN ('reserved','occupied','released')"));
    expect(service, contains('_checkReservationCapacity('));
    expect(service, contains('_createReservations('));
    expect(service, contains("SET state='released'"));
    expect(service, contains("AND state='reserved'"));
    expect(service, contains("'headcount_reservation_released'"));
  });

  test('request line binding and action capabilities stay explicit', () {
    final schema = migration.readAsStringSync();
    final service = data.readAsStringSync();

    expect(schema, contains('staffing_plan_line_id uuid NOT NULL'));
    expect(schema, contains('request department must match its staffing-plan line'));
    expect(service, contains("'can_approve_headcount_exception'"));
    expect(service, contains("'can_approve_budget_exception'"));
    expect(service, contains("'can_decide'"));
    expect(service, contains("'can_create': canCreate"));
    expect(service, isNot(contains('remaining_budget')));
  });
}
