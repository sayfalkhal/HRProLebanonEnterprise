import 'dart:io';

import 'package:test/test.dart';

// T088's audit-order correction is tracked in commit
// dd9c452f6eb99c66da46c7cacec86b670045eaa0. This T089 source contract checks
// that scoped policies preserve the audit table's append-only and closed-access
// boundaries. It deliberately reads only migrations 165/166/167; migration 169
// belongs to T088 and need not exist on this branch.
String migration(String name) =>
    File('../db/migrations/$name').readAsStringSync();

String compact(String source) =>
    source.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

String section(String source, String start, String end) {
  final a = source.indexOf(start);
  if (a < 0) throw StateError('Missing marker: $start');
  final b = source.indexOf(end, a + start.length);
  if (b < 0) throw StateError('Missing marker: $end');
  return source.substring(a, b);
}

void main() {
  final security = migration('167_recruitment_referral_security.sql');
  final schema = migration('166_recruitment_referrals.sql');
  final identity = migration('165_candidate_identity_consent.sql');
  final securitySql = compact(security);
  final schemaSql = compact(schema);

  group('F13 closed referral authorization (source only, NOT RUN)', () {
    test('uses stored request branch and explicit permission per operation', () {
      final insert = section(security, 'CREATE POLICY recruitment_referral_insert_scoped',
          'CREATE POLICY recruitment_referral_review_scoped');
      final review = section(security, 'CREATE POLICY recruitment_referral_review_scoped',
          'CREATE POLICY recruitment_referral_decide_scoped');
      final decide = section(security, 'CREATE POLICY recruitment_referral_decide_scoped',
          'CREATE POLICY recruitment_referral_withdraw_scoped');
      final withdraw = section(security, 'CREATE POLICY recruitment_referral_withdraw_scoped',
          '-- T088 restrictive activation gates');

      expect(insert, contains('FOR INSERT'));
      expect(review, contains('FOR UPDATE'));
      expect(decide, contains('FOR UPDATE'));
      expect(withdraw, contains('FOR UPDATE'));

      for (final (policy, permission) in [
        (insert, 'create'),
        (review, 'review'),
        (decide, 'decide'),
        (withdraw, 'withdraw'),
      ]) {
        expect(policy, contains('hr.recruitment_request_has_access('));
        expect(
          policy,
          contains("company_id,request_id,'recruitment.referral.$permission'"),
        );
      }

      // Scope is resolved from the persisted request, never a client branch.
      expect(insert, isNot(contains('branch_id')));
      expect(review, isNot(contains('branch_id')));
      expect(decide, isNot(contains('branch_id')));
      expect(withdraw, isNot(contains('branch_id')));
      expect(security, contains('hr.can_access_branch(p_company,p_branch,p_permission)'));
      expect(security, contains('hr.can_access(p_company,p_permission)'));
      expect(security, contains('m.company_id=p_company'));
      expect(security, contains('u.disabled_at IS NULL'));
      expect(security, contains('c.archived_at IS NULL'));

      expect(insert, contains("status='submitted' AND version=1"));
      expect(review, contains("status='submitted'"));
      expect(review, contains("status='under_review'"));
      expect(review, contains('created_by<>hr.actor_id()'));
      expect(decide, contains("status='under_review'"));
      expect(decide, contains("status IN ('accepted','rejected')"));
      expect(decide, contains('created_by<>hr.actor_id()'));
      expect(withdraw, contains("status='submitted'"));
      expect(withdraw, contains("status='withdrawn'"));
      expect(withdraw, contains('created_by=hr.actor_id()'));
    });

    test('restrictive RLS gates and table revocations stay closed', () {
      for (final (table, policy) in [
        ('recruitment_referral', 'recruitment_referral_activation_gate'),
        ('recruitment_referral_event', 'recruitment_referral_event_activation_gate'),
      ]) {
        expect(
          schemaSql,
          contains('alter table hr.$table enable row level security'),
        );
        expect(
          schemaSql,
          contains('alter table hr.$table force row level security'),
        );
        expect(
          schemaSql,
          contains(
            'create policy $policy on hr.$table as restrictive for all using (false) with check (false)',
          ),
        );
        expect(
          securitySql,
          contains(
            'revoke all privileges on table hr.$table from public,hr_app',
          ),
        );
      }

      for (final table in [
        'recruitment_candidate_identity',
        'recruitment_candidate_consent',
        'recruitment_candidate_identity_reference',
      ]) {
        final tableSql = compact(identity);
        expect(
          tableSql,
          contains('alter table hr.$table force row level security'),
        );
        expect(
          tableSql,
          contains('on hr.$table as restrictive for all using (false) with check (false)'),
        );
      }

      expect(
        securitySql,
        isNot(matches(RegExp(r'^\s*grant\s', multiLine: true))),
      );
      expect(securitySql, isNot(matches(RegExp(r'for\s+select'))));
      expect(securitySql, isNot(matches(RegExp(r'\bdrop\s+policy\b'))));
      expect(
        securitySql,
        isNot(matches(RegExp(
          r'(enable|disable|force|no force) row level security',
        ))),
      );
      expect(
        securitySql,
        isNot(matches(RegExp(
          r'create\s+policy\s+\w+\s+on\s+hr\.recruitment_referral_event\b',
        ))),
      );
    });

    test('audit events remain append-only, versioned, and inaccessible directly', () {
      expect(
        schemaSql,
        contains('unique(company_id,referral_id,version)'),
      );
      expect(
        schemaSql,
        contains('unique(company_id,referral_id,operation_id)'),
      );
      expect(
        schemaSql,
        contains(
          'foreign key(company_id,referral_id) references hr.recruitment_referral(company_id,referral_id)',
        ),
      );
      expect(
        schemaSql,
        contains(
          'create trigger recruitment_referral_event_append_only before update or delete or truncate on hr.recruitment_referral_event for each statement execute function hr.guard_recruitment_referral_event_append_only()',
        ),
      );
      expect(
        schemaSql,
        contains('recruitment referral events are append only'),
      );

      expect(
        securitySql,
        isNot(matches(RegExp(
          r'create\s+policy\s+\w+\s+on\s+hr\.recruitment_referral_event\b',
        ))),
      );
      expect(
        securitySql,
        isNot(matches(RegExp(
          r'grant\s+[^;]+\s+on\s+(table\s+)?hr\.recruitment_referral_event\b',
        ))),
      );
      expect(
        securitySql,
        contains('revoke all privileges on table hr.recruitment_referral_event from public,hr_app'),
      );
    });

    test('same-company identity, unique referral, and state guard remain required', () {
      expect(
        schemaSql,
        contains('unique(company_id,request_id,candidate_identity_id)'),
      );
      expect(schemaSql, contains('foreign key(company_id,request_id)'));
      expect(
        schemaSql,
        contains('foreign key(company_id,candidate_identity_id,consent_id)'),
      );
      expect(
        schemaSql,
        contains('foreign key(company_id,referrer_employee_id)'),
      );
      expect(
        schemaSql,
        contains('b.user_id=actor and b.status=\'active\''),
      );
      expect(schemaSql, contains("request_status is distinct from 'approved'"));
      expect(schemaSql, contains('new.version<>old.version+1'));
    });
  });
}
