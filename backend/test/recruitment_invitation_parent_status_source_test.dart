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
  final invitations =
      File('lib/src/data/recruitment_candidate_invitations.dart')
          .readAsStringSync();
  final requests =
      File('lib/src/data/recruitment_requests.dart').readAsStringSync();
  final migration =
      File('../db/migrations/151_recruitment_candidate_invitations.sql')
          .readAsStringSync();

  final issue = _section(
    invitations,
    'Future<Map<String, dynamic>> issue({',
    'Future<Map<String, dynamic>> revoke({',
  );
  final revoke = _section(
    invitations,
    'Future<Map<String, dynamic>> revoke({',
    'Future<Map<String, dynamic>> reissue({',
  );
  final reissue = _section(
    invitations,
    'Future<Map<String, dynamic>> reissue({',
    'Future<void> _lockApprovedRequest(',
  );
  final approvedRequestLock = _section(
    invitations,
    'Future<void> _lockApprovedRequest(',
    'Future<Map<String, dynamic>?> _lockedInvitation(',
  );
  final requestCloseOrCancel = _section(
    requests,
    'Future<Map<String, dynamic>> closeOrCancel({',
    'Future<Map<String, dynamic>> approvalPolicy({',
  );
  final invitationGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_recruitment_candidate_invitation()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_invitation()',
  );
  final invitationChildLock = _section(
    migration,
    'CREATE FUNCTION hr.guard_recruitment_request_invitation_children()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_request_invitation_children()',
  );

  group('F10 parent request status source contract (NOT RUN)', () {
    test('issue locks and validates the approved parent before invitation insert', () {
      expect(issue, contains('await _lockApprovedRequest(tx, company, request);'));
      expect(issue, contains("'recruitment.request.manage'"));
      expect(issue, contains("'recruitment.candidate_invitation.manage'"));
      expect(issue, contains('_requestBranches('));
      _expectBefore(
        issue,
        'await _lockApprovedRequest(tx, company, request);',
        'INSERT INTO hr.recruitment_candidate_invitation(',
      );
      expect(issue, contains('token_digest'));
      expect(issue, contains("'digest': tokenDigest"));
    });

    test('revoke locks approved parent before child read and status update', () {
      expect(revoke, contains('await _lockApprovedRequest(tx, company, request);'));
      _expectBefore(
        revoke,
        'await _lockApprovedRequest(tx, company, request);',
        'final before = await _lockedInvitation(',
      );
      _expectBefore(
        revoke,
        'await _lockApprovedRequest(tx, company, request);',
        'UPDATE hr.recruitment_candidate_invitation',
      );
      expect(revoke, contains("before['status'] != 'issued'"));
    });

    test('reissue locks approved parent before old-link mutation and replacement insert', () {
      expect(reissue, contains('await _lockApprovedRequest(tx, company, request);'));
      _expectBefore(
        reissue,
        'await _lockApprovedRequest(tx, company, request);',
        'final before = await _lockedInvitation(',
      );
      _expectBefore(
        reissue,
        'await _lockApprovedRequest(tx, company, request);',
        'UPDATE hr.recruitment_candidate_invitation',
      );
      _expectBefore(
        reissue,
        'await _lockApprovedRequest(tx, company, request);',
        'INSERT INTO hr.recruitment_candidate_invitation(',
      );
      expect(reissue, contains('replacement_invitation_id'));
    });

    test('shared service parent lock is company/request scoped and approved-only', () {
      expect(approvedRequestLock, contains('SELECT status'));
      expect(approvedRequestLock, contains('FROM hr.recruitment_request'));
      expect(approvedRequestLock, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(approvedRequestLock, contains('AND id=CAST(@request AS uuid)'));
      expect(approvedRequestLock, contains('FOR UPDATE'));
      expect(approvedRequestLock, contains("rows.single[0] != 'approved'"));
      expect(approvedRequestLock, contains('throw const OperationConflict();'));
    });

    test('direct INSERT locks parent; UPDATE fails closed with request-side child serialization', () {
      expect(migration, contains(
        'CREATE TRIGGER recruitment_candidate_invitation_guard\n'
        '  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_candidate_invitation',
      ));
      expect(invitationGuard, contains("IF TG_OP='INSERT' THEN"));
      expect(invitationGuard, contains(
        'SELECT r.status INTO request_status\n'
        '    FROM hr.recruitment_request r\n'
        '    WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id\n'
        '    FOR UPDATE;',
      ));
      expect(invitationGuard, contains('UPDATE already holds the invitation row'));
      expect(invitationGuard, contains(
        'WHERE r.company_id=OLD.company_id AND r.id=OLD.request_id;',
      ));
      expect(invitationGuard, contains(
        "IF request_status IS DISTINCT FROM 'approved' THEN",
      ));
      expect(invitationGuard, contains(
        'candidate invitation parent request is not approved',
      ));
      _expectBefore(
        invitationGuard,
        "IF TG_OP='INSERT' THEN",
        'FOR UPDATE;',
      );
      _expectBefore(
        invitationGuard,
        "IF request_status IS DISTINCT FROM 'approved' THEN",
        'RAISE EXCEPTION',
      );
    });

    test('parent status transition locks invitation children in deterministic order', () {
      expect(migration, contains(
        'CREATE TRIGGER a_recruitment_request_invitation_child_lock\n'
        '  BEFORE UPDATE OF status ON hr.recruitment_request',
      ));
      expect(invitationChildLock, contains(
        "IF OLD.status='approved' AND NEW.status IS DISTINCT FROM OLD.status THEN",
      ));
      expect(invitationChildLock, contains(
        'WHERE i.company_id=OLD.company_id AND i.request_id=OLD.id',
      ));
      expect(invitationChildLock, contains('ORDER BY i.invitation_id'));
      expect(invitationChildLock, contains('FOR UPDATE'));
      _expectBefore(
        migration,
        'CREATE TRIGGER a_recruitment_request_invitation_child_lock',
        'CREATE FUNCTION hr.guard_recruitment_request_invitation_children()',
      );
    });

    test('cancel keeps invitation records and statuses; deletion stays forbidden', () {
      expect(requestCloseOrCancel, contains("status = action == 'close' ? 'closed' : 'cancelled'"));
      expect(requestCloseOrCancel, isNot(contains(
        'UPDATE hr.recruitment_candidate_invitation',
      )));
      expect(requestCloseOrCancel, isNot(contains(
        'DELETE FROM hr.recruitment_candidate_invitation',
      )));
      expect(invitationChildLock, isNot(contains(
        'UPDATE hr.recruitment_candidate_invitation',
      )));
      expect(invitationChildLock, isNot(contains(
        'DELETE FROM hr.recruitment_candidate_invitation',
      )));
      expect(invitationGuard, contains('candidate invitation deletion is forbidden'));
    });
  });
}

/*
 * Owner-approved #736 option 2: preserve linked invitation rows and status
 * during cancellation, while denying subsequent mutations unless the parent
 * request remains approved. No public or candidate data flow is added here.
 * Luna configuration: UNVERIFIED. Tests remain NOT RUN.
 */
