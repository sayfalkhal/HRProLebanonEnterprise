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
      expect(migration,contains('REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_offer_lifecycle_gate FROM PUBLIC'));
      expect(migration,contains('legal_basis_reference text'));
      expect(migration,contains('enabled_by uuid REFERENCES hr.app_user(id)'));
      expect(migration,contains('enabled_at timestamptz'));
      expect(migration,contains('CREATE FUNCTION hr.recruitment_offer_lifecycle_enabled()'));
      expect(migration,contains('COALESCE((SELECT enabled'));
      expect(migration,contains('FROM hr.recruitment_offer_lifecycle_gate WHERE singleton),false)'));
      expect(migration,contains('REVOKE ALL ON FUNCTION hr.recruitment_offer_lifecycle_enabled() FROM PUBLIC'));
      expect(migration,contains('GRANT EXECUTE ON FUNCTION hr.recruitment_offer_lifecycle_enabled() TO hr_app'));
      expect(RegExp(
        r'GRANT\b[^;]*\bON\s+(?:TABLE\s+)?hr\.recruitment_offer_lifecycle_gate\b[^;]*\bTO\b[^;]*\b(?:PUBLIC|hr_app)\b[^;]*;',
        caseSensitive:false,
      ).hasMatch(migration),isFalse);
      expect(data,contains('SELECT hr.recruitment_offer_lifecycle_enabled()'));
      expect(data,contains('rows.isNotEmpty && rows.single[0]==true'));
      expect(data,isNot(contains('UPDATE hr.recruitment_offer_lifecycle_gate')));
      expect(route,isNot(contains('recruitment_offer_lifecycle_gate')));
      expect(migration,contains("RAISE EXCEPTION 'offer_lifecycle_disabled'"));
      expect(route,contains("'error':'offer_lifecycle_disabled'"));
    });

    test('replacement database guard preserves approved request and consumed invitation checks', () {
      final guardStart=migration.indexOf(
        'CREATE OR REPLACE FUNCTION hr.guard_recruitment_offer()',
      );
      expect(guardStart,isNonNegative);
      final guardEnd=migration.indexOf(
        'REVOKE ALL ON FUNCTION hr.guard_recruitment_offer()',guardStart,
      );
      expect(guardEnd,greaterThan(guardStart));
      final guard=migration.substring(guardStart,guardEnd);

      expect(guard,contains("IF TG_OP='INSERT' THEN"));
      expect(guard,contains('JOIN hr.recruitment_candidate_invitation i'));
      expect(guard,contains('JOIN hr.recruitment_headcount_reservation h'));
      expect(guard,contains('FOR UPDATE OF r'));
      expect(guard,contains("request_status IS DISTINCT FROM 'approved'"));
      expect(guard,contains("invitation_status IS DISTINCT FROM 'consumed'"));
      expect(guard,contains('invitation_reservation IS DISTINCT FROM NEW.reservation_id'));
      expect(guard,contains('invitation_seat IS DISTINCT FROM NEW.seat_ordinal'));
      expect(guard,contains("NEW.status<>'draft' OR NEW.version<>1"));
      expect(guard,contains('NEW.created_operation<>operation OR NEW.last_operation<>operation'));
      expect(guard,contains('SELECT status INTO request_status'));
      expect(guard,contains('WHERE company_id=OLD.company_id AND id=OLD.request_id'));
      expect(guard,contains('offer mutations require an approved parent request'));
      expect(guard,contains('lifecycle_enabled:=hr.recruitment_offer_lifecycle_enabled()'));
      expect(guard,contains('IF NOT lifecycle_enabled THEN'));
      expect(guard,contains("RAISE EXCEPTION 'offer_lifecycle_disabled'"));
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

    test('data accept and reject are deny-only until recipient identity is approved', () {
      final acceptStart=data.indexOf(
        'Future<Map<String,dynamic>> acceptOffer({',
      );
      expect(acceptStart,isNonNegative);
      final rejectStart=data.indexOf(
        'Future<Map<String,dynamic>> rejectOffer({',acceptStart,
      );
      expect(rejectStart,greaterThan(acceptStart));
      final expireStart=data.indexOf(
        'Future<Map<String,dynamic>> expireOffer({',rejectStart,
      );
      expect(expireStart,greaterThan(rejectStart));
      final accept=data.substring(acceptStart,rejectStart);
      final reject=data.substring(rejectStart,expireStart);

      for (final method in [accept,reject]) {
        expect(method,contains('throw const OperationDenied()'));
        expect(method,isNot(contains('_transition(')));
      }
    });
  });
}
