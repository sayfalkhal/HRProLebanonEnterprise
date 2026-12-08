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
  final workflow =
      File('lib/src/data/recruitment_offer_workflow.dart').readAsStringSync();
  final offers =
      File('lib/src/data/recruitment_offers.dart').readAsStringSync();
  final requests =
      File('lib/src/data/recruitment_requests.dart').readAsStringSync();
  final migration =
      File('../db/migrations/153_recruitment_offers_actual_start.sql')
          .readAsStringSync();

  final offerList = _section(
    workflow,
    'Future<Map<String,dynamic>> list({',
    'Future<Map<String,dynamic>> create({',
  );
  final create = _section(
    workflow,
    'Future<Map<String,dynamic>> create({',
    'Future<Map<String,dynamic>> updateDraft({',
  );
  final updateDraft = _section(
    workflow,
    'Future<Map<String,dynamic>> updateDraft({',
    'Future<Map<String,dynamic>> submit({',
  );
  final submit = _section(
    workflow,
    'Future<Map<String,dynamic>> submit({',
    'Future<Map<String,dynamic>> approve({',
  );
  final approve = _section(
    workflow,
    'Future<Map<String,dynamic>> approve({',
    'Future<Map<String,dynamic>> _transition({',
  );
  final transition = _section(
    workflow,
    'Future<Map<String,dynamic>> _transition({',
    'Future<void> _lockApprovedRequest(',
  );
  final approvedRequestLock = _section(
    workflow,
    'Future<void> _lockApprovedRequest(',
    'Future<List<String>?> _requestBranches(',
  );
  final actualStart = _section(
    offers,
    'Future<Map<String, dynamic>> confirmActualStart({',
    'Future<List<String>?> _requestBranches(',
  );
  final requestCloseOrCancel = _section(
    requests,
    'Future<Map<String, dynamic>> closeOrCancel({',
    'Future<Map<String, dynamic>> approvalPolicy({',
  );
  final offerGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_recruitment_offer()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_offer()',
  );
  final requestOfferChildLock = _section(
    migration,
    'CREATE FUNCTION hr.lock_offer_children_before_request_exit()',
    'REVOKE ALL ON FUNCTION hr.lock_offer_children_before_request_exit()',
  );

  group('F12 parent request status source contract (NOT RUN)', () {
    test('offer list capabilities are false unless the parent request is approved', () {
      final capabilityQuery = _section(
        offerList,
        'final capabilityRows=await tx.execute(',
        'if(capabilityRows.isEmpty) throw const OperationDenied();',
      );
      expect(capabilityQuery, contains(
        "SELECT status='approved' AS is_approved",
      ));
      expect(capabilityQuery, contains(
        'COALESCE((SELECT is_approved FROM request_state),false)',
      ));
      for (final capability in [
        'AS can_manage',
        'AS can_approve',
        'AS can_confirm_actual_start',
      ]) {
        expect(capabilityQuery, contains(capability));
      }
      expect(capabilityQuery, contains(
        "'recruitment.request.manage'",
      ));
      expect(offerList, contains(
        "item['can_approve'] = canApprove &&",
      ));
      expect(offerList, contains("createdBy != actor"));
    });

    test('create locks an approved parent before inserting an offer', () {
      expect(create, contains('await _lockApprovedRequest(tx,company,request);'));
      expect(create, contains("permission:'recruitment.offer.manage'"));
      expect(create, contains("'recruitment.request.manage','recruitment.offer.manage'"));
      expect(create, contains('resolveScopeBranches:(tx)=>_requestBranches(tx,company,request)'));
      _expectBefore(
        create,
        'await _lockApprovedRequest(tx,company,request);',
        'INSERT INTO hr.recruitment_offer(',
      );
    });

    test('draft update locks approved parent before locking and updating the linked offer', () {
      expect(updateDraft, contains('await _lockApprovedRequest(tx,company,request);'));
      _expectBefore(
        updateDraft,
        'await _lockApprovedRequest(tx,company,request);',
        'SELECT status,version FROM hr.recruitment_offer',
      );
      _expectBefore(
        updateDraft,
        'await _lockApprovedRequest(tx,company,request);',
        'UPDATE hr.recruitment_offer',
      );
      expect(updateDraft, contains('request_id=CAST(@request AS uuid)'));
    });

    test('submit and approve use a parent-locked transition and reject non-approved parents', () {
      expect(submit, contains("event:'submitted_for_approval',from:'draft',to:'pending_approval'"));
      expect(approve, contains("event:'approved',from:'pending_approval',to:'approved'"));
      expect(submit, contains('=> _transition('));
      expect(approve, contains('=> _transition('));
      expect(transition, contains('await _lockApprovedRequest(tx,company,request);'));
      _expectBefore(
        transition,
        'await _lockApprovedRequest(tx,company,request);',
        'SELECT status,version,created_by::text FROM hr.recruitment_offer',
      );
      _expectBefore(
        transition,
        "if(current.single[0]!=from ||",
        'UPDATE hr.recruitment_offer',
      );
      expect(transition, contains("scopePermissions:['recruitment.request.manage',permission]"));
    });

    test('shared parent lock is company/request scoped, FOR UPDATE, and fails closed', () {
      expect(approvedRequestLock, contains('SELECT status FROM hr.recruitment_request'));
      expect(approvedRequestLock, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(approvedRequestLock, contains('AND id=CAST(@request AS uuid)'));
      expect(approvedRequestLock, contains('FOR UPDATE'));
      expect(approvedRequestLock, contains(
        "if(rows.isEmpty || rows.single[0]!='approved')",
      ));
      expect(approvedRequestLock, contains('throw const OperationDenied();'));
    });

    test('actual-start locks and validates approved parent before offer/reservation locks', () {
      expect(actualStart, contains('requestLock.isEmpty || requestLock.single[0]!=\'approved\''));
      expect(actualStart, contains('throw const OperationDenied();'));
      expect(actualStart, contains('FOR UPDATE OF o,h'));
      _expectBefore(
        actualStart,
        'FROM hr.recruitment_request',
        'FOR UPDATE OF o,h',
      );
      _expectBefore(
        actualStart,
        "requestLock.single[0]!='approved'",
        'FOR UPDATE OF o,h',
      );
      expect(actualStart, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(actualStart, contains('AND id=CAST(@request AS uuid)'));
    });

    test('database INSERT and UPDATE trigger rejects writes after parent leaves approved', () {
      expect(migration, contains(
        'CREATE TRIGGER recruitment_offer_guard\n'
        '  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_offer',
      ));
      expect(offerGuard, contains("IF TG_OP='INSERT' THEN"));
      expect(offerGuard, contains('FOR UPDATE OF r'));
      expect(offerGuard, contains("request_status IS DISTINCT FROM 'approved'"));
      expect(offerGuard, contains(
        'SELECT status INTO request_status\n'
        '  FROM hr.recruitment_request\n'
        '  WHERE company_id=OLD.company_id AND id=OLD.request_id;',
      ));
      expect(offerGuard, contains('For direct UPDATEs this read is'));
      expect(offerGuard, contains('intentionally nonlocking'));
      expect(offerGuard, isNot(contains(
        'WHERE company_id=OLD.company_id AND id=OLD.request_id\n  FOR UPDATE;',
      )));
      expect(offerGuard, contains('offer mutations require an approved parent request'));
      _expectBefore(
        offerGuard,
        "IF TG_OP='INSERT' THEN",
        'FOR UPDATE OF r',
      );
      _expectBefore(
        offerGuard,
        'SELECT status INTO request_status',
        "IF request_status IS DISTINCT FROM 'approved' THEN",
      );
      _expectBefore(
        offerGuard,
        "IF request_status IS DISTINCT FROM 'approved' THEN",
        'RAISE EXCEPTION',
      );
    });

    test('request-exit trigger locks offer children before close guard', () {
      const dollar = r'$';
      expect(migration, contains(
        'CREATE TRIGGER a_recruitment_request_offer_child_lock\n'
        '  BEFORE UPDATE ON hr.recruitment_request',
      ));
      expect(requestOfferChildLock, contains(
        "IF OLD.status='approved' AND NEW.status IN ('cancelled','closed') THEN",
      ));
      expect(requestOfferChildLock, contains(
        'WHERE o.company_id=NEW.company_id AND o.request_id=NEW.id',
      ));
      expect(requestOfferChildLock, contains('ORDER BY o.offer_id'));
      expect(requestOfferChildLock, contains('FOR UPDATE'));
      expect(requestOfferChildLock, contains(
        'SET search_path=pg_catalog,hr AS ' + dollar +
        'lock_offer_children_before_request_exit' + dollar,
      ));
      expect(requestOfferChildLock, contains(
        dollar + 'lock_offer_children_before_request_exit' + dollar + ';',
      ));
      _expectBefore(
        migration,
        'CREATE TRIGGER a_recruitment_request_offer_child_lock',
        'CREATE TRIGGER recruitment_request_close_open_path_guard',
      );
    });

    test('request cancellation preserves linked offer status without child cancellation', () {
      expect(requestCloseOrCancel, contains("action == 'cancel'"));
      expect(requestCloseOrCancel, contains("status = action == 'close' ? 'closed' : 'cancelled'"));
      expect(requestCloseOrCancel, isNot(contains('UPDATE hr.recruitment_offer')));
      expect(requestCloseOrCancel, isNot(contains('DELETE FROM hr.recruitment_offer')));
      expect(requestCloseOrCancel, isNot(contains("status='withdrawn'")));
      expect(requestCloseOrCancel, isNot(contains("status='rejected'")));
    });
  });
}

/*
 * Owner-approved #736 option 2: cancellation/release retains linked offer rows
 * and statuses; later F12 mutations require an approved parent request.
 * Service and direct SQL paths are checked as source assertions only.
 * Luna 6 High configuration: UNVERIFIED; runtime is UNVERIFIED. Tests remain NOT RUN.
 */
,
      ));
      expect(requestOfferChildLock, contains(
        '\lock_offer_children_before_request_exit\$;',
      ));
      expect(requestOfferChildLock, contains('ORDER BY o.offer_id'));
      expect(requestOfferChildLock, contains('FOR UPDATE'));
      _expectBefore(
        migration,
        'CREATE TRIGGER a_recruitment_request_offer_child_lock',
        'CREATE TRIGGER recruitment_request_close_open_path_guard',
      );
    });

    test('request cancellation preserves linked offer status without child cancellation', () {
      expect(requestCloseOrCancel, contains("action == 'cancel'"));
      expect(requestCloseOrCancel, contains("status = action == 'close' ? 'closed' : 'cancelled'"));
      expect(requestCloseOrCancel, isNot(contains('UPDATE hr.recruitment_offer')));
      expect(requestCloseOrCancel, isNot(contains('DELETE FROM hr.recruitment_offer')));
      expect(requestCloseOrCancel, isNot(contains("status='withdrawn'")));
      expect(requestCloseOrCancel, isNot(contains("status='rejected'")));
    });
  });
}

/*
 * Owner-approved #736 option 2: cancellation/release retains linked offer rows
 * and statuses; later F12 mutations require an approved parent request.
 * Service and direct SQL paths are checked as source assertions only.
 * Luna 6 High configuration: UNVERIFIED; runtime is UNVERIFIED. Tests remain NOT RUN.
 */
