import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration=File('../db/migrations/168_recruitment_offer_lifecycle.sql')
      .readAsStringSync();
  final baseMigration=File('../db/migrations/153_recruitment_offers_actual_start.sql')
      .readAsStringSync();
  final data=File('lib/src/data/recruitment_offer_workflow.dart')
      .readAsStringSync();
  final route=File('lib/src/infrastructure/recruitment_offer_workflow_request.dart')
      .readAsStringSync();

  group('F12 offer lifecycle source contract (NOT RUN)', () {
    test('lifecycle activation remains explicitly fail-closed', () {
      expect(migration,contains('enabled boolean NOT NULL DEFAULT false'));
      expect(migration,contains('VALUES(true,false)'));
      expect(migration,contains('REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_offer_lifecycle_gate FROM hr_app'));
      expect(migration,contains('legal_basis_reference text'));
      expect(migration,contains('enabled_by uuid REFERENCES hr.app_user(id)'));
      expect(migration,contains('enabled_at timestamptz'));
      expect(migration,contains('CREATE FUNCTION hr.recruitment_offer_lifecycle_enabled()'));
      expect(data,contains('SELECT hr.recruitment_offer_lifecycle_enabled()'));
      expect(migration,contains("RAISE EXCEPTION 'offer_lifecycle_disabled'"));
      expect(route,contains("'error':'offer_lifecycle_disabled'"));
    });

    test('each lifecycle transition is versioned and keeps approved terms fixed', () {
      for (final pair in [
        "('sent','offer_sent')",
        "('accepted','offer_accepted')",
        "('rejected','offer_rejected')",
        "('expired','offer_expired')",
      ]) {
        expect(migration,contains(pair));
      }
      expect(migration,contains('NEW.version<>OLD.version+1'));
      expect(migration,contains('offer identity or version is immutable'));
      expect(migration,contains('NEW.approved_by IS DISTINCT FROM OLD.approved_by'));
      expect(migration,contains('NEW.approved_at IS DISTINCT FROM OLD.approved_at'));
      expect(migration,contains('NEW.salary_amount,NEW.salary_currency,NEW.pay_period'));
      expect(migration,contains('NEW.expected_start_date,NEW.expires_at,NEW.actual_start_date'));
      expect(migration,contains('offer lifecycle cannot alter approved terms'));
      expect(data,contains('FOR UPDATE'));
      expect(data,contains('AND status=@from AND version=@version'));
      expect(data,contains('AND version<2147483647'));
      expect(data,contains('throw const OperationConflict()'));
    });

    test('send, response and expiry enforce status and UTC time boundaries', () {
      expect(migration,contains("OLD.status<>'approved' OR NEW.status<>'sent'"));
      expect(migration,contains('OLD.expires_at<=now()'));
      expect(migration,contains("OLD.status<>'sent' OR OLD.expires_at>now()"));
      expect(migration,contains("OLD.status<>'sent' OR OLD.expires_at<=now()"));
      expect(data,contains("event:'offer_sent',from:'approved',to:'sent'"));
      expect(data,contains("event:'offer_accepted',from:'sent',to:'accepted'"));
      expect(data,contains("event:'offer_rejected',from:'sent',to:'rejected'"));
      expect(data,contains("event:'offer_expired',from:'sent',to:'expired'"));
    });

    test('each committed version writes a matching append-only event once', () {
      expect(data,contains('operations.apply('));
      expect(data,contains('canonicalInput:jsonEncode(['));
      expect(data,contains("'recruitment_offer.$event',request,offer,version"));
      expect(data,contains("permission:'recruitment.offer.manage'"));
      expect(data,contains("permission:'recruitment.offer.respond'"));
      expect(data,contains("scopePermissions:['recruitment.request.manage',permission]"));
      expect(data,contains('await _event(tx,company:company,offer:offer'));
      expect(data,contains('INSERT INTO hr.recruitment_offer_event'));
      expect(baseMigration,contains('UNIQUE(company_id,offer_id,version)'));
      expect(baseMigration,contains('offer events are append-only'));
      expect(baseMigration,contains('offer version lacks matching audit event'));
      expect(baseMigration,contains('DEFERRABLE INITIALLY DEFERRED'));
    });

    test('HTTP actions require expected version and operation ID with no body', () {
      expect(route,contains("if(offer!=null && action!=null && request.method=='POST')"));
      expect(route,contains('await _emptyBody(request)'));
      expect(route,contains('final version=expectedVersion(request)'));
      expect(route,contains('final operation=operationId(request)'));
      expect(route,contains("case 'send':"));
      expect(route,contains('workflow.sendOffer('));
      expect(route,contains("case 'expire':"));
      expect(route,contains('workflow.expireOffer('));
      expect(route,contains("if({'send','accept','reject','expire'}.contains(action)"));
      expect(route,contains('!await workflow.lifecycleEnabled()'));
    });

    test('candidate accept and reject remain blocked without candidate identity', () {
      expect(route,contains("case 'accept' || 'reject':"));
      expect(route,contains('A staff session is not proof that the candidate is the offer'));
      expect(route,contains("'error':'offer_lifecycle_disabled'"));
      expect(route,isNot(contains('workflow.acceptOffer(')));
      expect(route,isNot(contains('workflow.rejectOffer(')));
    });
  });
}
