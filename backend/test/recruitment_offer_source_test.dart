import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration=
      File('../db/migrations/153_recruitment_offers_actual_start.sql')
          .readAsStringSync();
  final data=File('lib/src/data/recruitment_offers.dart').readAsStringSync();
  final route=File('lib/src/infrastructure/recruitment_offer_request.dart')
      .readAsStringSync();
  final api=File('lib/src/infrastructure/api.dart').readAsStringSync();
  final workflow=File('lib/src/data/recruitment_offer_workflow.dart')
      .readAsStringSync();
  final workflowRoute=File(
    'lib/src/infrastructure/recruitment_offer_workflow_request.dart',
  ).readAsStringSync();

  group('F12 offer and actual-start source contract (NOT RUN)', () {
    test('offer terms are typed, bounded and tied to one consumed seat', () {
      expect(migration,contains('salary_currency text NOT NULL'));
      expect(migration,contains("IN ('USD','LBP')"));
      expect(migration,contains("IN ('monthly','daily','hourly')"));
      expect(migration,contains('salary_amount<10000000000000000'));
      expect(migration,contains('FOREIGN KEY(company_id,invitation_id)'));
      expect(migration,contains('recruitment_offer_one_active_seat'));
      expect(migration,contains("invitation_status IS DISTINCT FROM 'consumed'"));
      expect(migration,isNot(contains('candidate_email')));
      expect(migration,isNot(contains('salary_amount numeric NOT NULL DEFAULT')));
    });

    test('approval is distinct and every changed version has an append-only event', () {
      expect(migration,contains("actor=OLD.created_by"));
      expect(migration,contains("NEW.status='pending_approval' AND OLD.status='approved'"));
      expect(migration,contains("NEW.last_change_kind<>'approval_reset'"));
      expect(migration,contains('offer events are append-only'));
      expect(migration,contains('offer version lacks matching audit event'));
      expect(migration,contains('DEFERRABLE INITIALLY DEFERRED'));
    });

    test('actual start is explicit, same-company and advances one seat once', () {
      expect(migration,contains("NEW.status='actual_start_confirmed' AND OLD.status='accepted'"));
      expect(migration,contains('NEW.actual_start_date>CURRENT_DATE'));
      expect(migration,contains('offer version is exhausted'));
      expect(data,contains('version<2147483647'));
      expect(migration,contains('FOREIGN KEY(company_id,employee_id)'));
      expect(migration,contains('recruitment_headcount_reservation_seat'));
      expect(migration,contains('occupied_quantity='));
      expect(migration,contains('actual-start offer lacks its occupied seat and reservation count'));
      expect(migration,contains('occupied count requires one audited actual-start offer'));
      expect(migration,contains('occupied reservation seats are immutable'));
    });

    test('data transaction binds actor, operation, version and request scope', () {
      expect(data,contains("'recruitment.offer.manage'"));
      expect(data,contains("'recruitment.request.manage'"));
      expect(data,contains('FOR UPDATE OF o,h'));
      expect(data,contains("status='accepted' AND version=@version"));
      expect(data,contains('INSERT INTO hr.recruitment_offer_event'));
      expect(data,contains('INSERT INTO hr.recruitment_headcount_reservation_seat'));
      expect(data,contains('occupied_quantity=occupied_quantity+1'));
      expect(data,contains('array_append(occupied_seat_ordinals,@seat)'));
      expect(migration,contains('CREATE OR REPLACE FUNCTION hr.guard_recruitment_budget_reservation_update()'));
      expect(migration,contains('CREATE OR REPLACE FUNCTION hr.guard_recruitment_budget_allocation_range()'));
      expect(migration,contains('occupied seat identity requires one audited actual start'));
      expect(data,isNot(contains('unnest(r.occupied_seat_ordinals)')));
      expect(data,isNot(contains('hr.recruitment_occupied_seat_count(')));
      expect(migration,contains('CREATE FUNCTION hr.recruitment_occupied_seat_count('));
      expect(migration,contains("'recruitment.request.manage'"));
      expect(migration,contains('employee IDs'));
      expect(data,contains('recruitment_offer.confirm_actual_start'));
      expect(data,isNot(contains('payroll')));
    });

    test('route accepts explicit actual-start confirmation and is registered', () {
      expect(route,contains('/offers/'));
      expect(route,contains('/actual-start'));
      expect(route,contains("'version','employee_id','actual_start_date'"));
      expect(route,contains('Start date must be today or earlier.'));
      expect(api,contains("import 'recruitment_offer_request.dart';"));
      expect(api,contains('_recruitmentOfferRequest.handle(request)'));
    });

    test('internal offer draft, submit and approval are versioned and scoped', () {
      expect(workflow,contains("i.status='consumed'"));
      expect(workflow,contains("status IN ('draft','approved') AND version=@version"));
      expect(workflow,contains('version<2147483647'));
      expect(workflow,contains("'approval_reset'"));
      expect(workflow,contains("event:'submitted_for_approval'"));
      expect(workflow,contains("permission:'recruitment.offer.approve'"));
      expect(workflow,contains("scopePermissions:['recruitment.request.manage',permission]"));
      expect(workflow,contains('SELECT status,version FROM hr.recruitment_offer'));
      expect(workflow,contains('throw const OperationConflict()'));
      expect(workflow,contains('actor:actor'));
      expect(workflow,contains('recruitment.offer.manage'));
      expect(workflow,contains('recruitment.request.manage'));
      expect(workflow,contains('_event('));
      expect(workflowRoute,contains("offers(?:/"));
      expect(workflowRoute,contains('submit|approve'));
      expect(workflowRoute,contains('submit|approve'));
      expect(api,contains("import 'recruitment_offer_workflow_request.dart';"));
      expect(api,contains('_recruitmentOfferWorkflowRequest.handle(request)'));
      expect(workflowRoute,isNot(contains('candidate_response')));
      expect(workflowRoute,isNot(contains('accept')));
    });

    test('offers have no candidate send or response route pending legal approval', () {
      expect(route,isNot(contains('sendEmail')));
      expect(route,isNot(contains('candidate_response')));
      expect(migration,isNot(contains('candidate_email')));
    });
  });
}
