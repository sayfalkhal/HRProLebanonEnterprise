import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration =
      File('../db/migrations/151_recruitment_candidate_invitations.sql')
          .readAsStringSync();
  final data =
      File('lib/src/data/recruitment_candidate_invitations.dart').readAsStringSync();
  final route = File(
    'lib/src/infrastructure/recruitment_candidate_invitation_request.dart',
  ).readAsStringSync();
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();

  group('F10 candidate invitation source contract (NOT RUN)', () {
    test('persists token digest and reserved-seat identity only', () {
      expect(
        migration,
        contains("token_digest text NOT NULL UNIQUE CHECK (token_digest ~ '^[a-f0-9]{64}$')"),
      );
      expect(migration, contains('request_id uuid NOT NULL'));
      expect(migration, contains('reservation_id uuid NOT NULL'));
      expect(migration, contains('seat_ordinal integer NOT NULL CHECK (seat_ordinal>0)'));
      expect(migration, contains('FOREIGN KEY(company_id,reservation_id)'));
      expect(migration, contains(
        'recruitment_candidate_invitation_one_issued_seat',
      ));
      expect(migration, isNot(contains('candidate_email')));
      expect(migration, isNot(contains('candidate_phone')));
      expect(migration, isNot(contains('raw_token')));
    });

    test('issue guard requires approved request and an existing reserved ordinal', () {
      expect(migration, contains("request_status IS DISTINCT FROM 'approved'"));
      expect(migration, contains('NEW.seat_ordinal>seat_count'));
      expect(migration, contains("NEW.status<>'issued'"));
      expect(migration, contains('NEW.expires_at<=now()'));
    });

    test('updates are one-way, versioned and same-seat reissue only', () {
      expect(migration, contains('NEW.version<>OLD.version+1'));
      expect(migration, contains("OLD.status<>'issued'"));
      expect(migration, contains('replacement invitation must target the same reserved seat'));
      expect(migration, contains("status IN ('revoked','expired')"));
      expect(migration, contains("OLD.status IN ('revoked','expired')"));
      expect(migration, contains('replacement.status=\'issued\''));
      expect(migration, contains('NEW.status=\'consumed\''));
      expect(migration, contains('OLD.expires_at<=now()'));
      expect(migration, contains('candidate invitation deletion is forbidden'));
    });

    test('reissue accepts only unlinked issued or terminal invitations and audits the link', () {
      expect(
        data,
        contains("const reissuableStatuses = {'issued', 'revoked', 'expired'};"),
      );
      expect(data, contains("before['replacement_invitation_id'] != null"));
      expect(data, contains("type: 'replacement_linked'"));
      expect(migration, contains("'replacement_linked'"));
      expect(migration, contains("NEW.version<>OLD.version+1"));
      expect(migration, contains("e.event_type=CASE"));
      expect(migration, contains("OLD.status IN ('revoked','expired')"));
      expect(data, contains("!reissuableStatuses.contains(status)"));
    });

    test('reissue rejects version exhaustion before every required increment', () {
      expect(data, contains('static const _maxInvitationVersion = 2147483647;'));
      expect(data, contains("final requiredVersionIncrements = status == 'issued' ? 2 : 1;"));
      expect(data, contains('version > _maxInvitationVersion - requiredVersionIncrements'));
      expect(migration, contains("OLD.version>=2147483647"));
      expect(migration, contains('NEW.version<>OLD.version+1'));
    });

    test('every state version is actor/operation bound and audited', () {
      expect(migration, contains('invitation mutation requires actor and operation'));
      expect(migration, contains('invitation event actor/operation mismatch'));
      expect(migration, contains('DEFERRABLE INITIALLY DEFERRED'));
      expect(migration, contains('invitation version lacks matching audit event'));
      expect(migration, contains(
        [
          r'SET search_path=pg_catalog,hr AS $$',
          'BEGIN',
          '  IF NOT EXISTS',
        ].join('\n'),
      ));
      expect(migration, contains(
        [
          'END',
          r'$$;',
          'REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_invitation_event_presence()',
        ].join('\n'),
      ));
      expect(migration, contains('candidate invitation events are append-only'));
    });

    test('read and manage permissions are explicit and scoped to the request', () {
      expect(migration, contains('recruitment.candidate_invitation.read'));
      expect(migration, contains('recruitment.candidate_invitation.manage'));
      expect(migration, contains('CREATE OR REPLACE FUNCTION hr.recruitment_scope_access('));
      expect(migration, contains('ENABLE ROW LEVEL SECURITY'));
      expect(migration, contains('hr.recruitment_request_has_access('));
      expect(migration, contains("interval '7 days'"));
    });
    test('tokens are cryptographically generated and only returned once', () {
      expect(route, contains('Random.secure()'));
      expect(route, contains('sha256.convert(utf8.encode(secret))'));
      expect(route, contains("payload['token'] = secret"));
      expect(route, contains("payload['token_available'] = false"));
      expect(route, contains('onReplay: () => replay = true'));
      expect(route, contains('replay ? 200 : 201'));
      expect(route, contains("payload['token_available'] = true"));
      expect(route, isNot(contains('print(')));
      expect(route, isNot(contains('debugPrint(')));
      expect(route, isNot(contains('logger.')));
      expect(route, isNot(contains('token_digest')));
      expect(route, isNot(contains('candidate_email')));
      expect(route, isNot(contains('sendEmail')));
      expect(data, contains('required String tokenDigest'));
      expect(data, isNot(contains('token_digest::text')));
      expect(data, isNot(contains('secret')));
    });

    test('expiry accepts only a future zoned timestamp and defaults to seven days', () {
      expect(route, contains("RegExp(r'^\\d{4}-\\d{2}-\\d{2}T"));
      expect(route, contains('DateTime.tryParse(rawExpiry)?.toUtc()'));
      expect(route, contains('!parsed.isAfter(DateTime.now().toUtc())'));
      expect(data, contains("now()+interval '7 days'"));
      expect(migration, contains('expires_at<=now()'));
      const expiredAtOrBeforeNow =
          "final expired = !_date(\n"
          "        before['expires_at'] as String,\n"
          "      ).isAfter(DateTime.now().toUtc());";
      expect(data, contains(expiredAtOrBeforeNow));
      expect(data.split(expiredAtOrBeforeNow).length - 1, 2);
    });

    test('issue body rejects candidate PII and identity or consent fields', () {
      expect(route, contains("const allowed = {'reservation_id','seat_ordinal','expires_at'};"));
      expect(route, contains('body.keys.any((key) => !allowed.contains(key))'));
      for (final forbiddenField in [
        'candidate_id',
        'candidate_email',
        'candidate_phone',
        'full_name',
        'resume',
        'consent_record_id',
      ]) {
        expect(route, isNot(contains(forbiddenField)));
        expect(data, isNot(contains(forbiddenField)));
      }
      expect(route, isNot(contains("payload['candidate")));
      expect(route, isNot(contains("payload['email'")));
    });

    test('denials and conflicts expose generic errors without candidate or invitation data', () {
      expect(route, contains("jsonReply(request.response, 403, {'error': 'forbidden'})"));
      expect(route, contains("'error': 'candidate_invitation_conflict'"));
      expect(route, isNot(contains("'candidate_name'")));
      expect(route, isNot(contains("'candidate_email'")));
      expect(route, isNot(contains("'invitation_id':")));
      expect(data, contains("permission: 'recruitment.candidate_invitation.manage'"));
      expect(data, contains("'recruitment.request.manage'"));
      expect(data, contains('resolveScopeBranches: (tx) => _requestBranches'));
    });

    test('invitation routes are reachable through the API dispatcher', () {
      expect(api, contains("import 'recruitment_candidate_invitation_request.dart';"));
      expect(api, contains('_recruitmentCandidateInvitationRequest.handle(request)'));
      expect(route, contains('recruitment.candidate_invitation.manage'));
      expect(data, contains('recruitment.candidate_invitation.manage'));
      expect(data, contains('recruitment.request.manage'));
      expect(data, contains('recruitment.request.read'));
    });
  });
}
