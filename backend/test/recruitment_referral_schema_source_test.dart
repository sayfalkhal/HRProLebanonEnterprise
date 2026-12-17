import 'dart:io';

import 'package:test/test.dart';

String _compactSql(String source) =>
    source.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

String _functionBody(String sql, String declaration) {
  final start = sql.indexOf(declaration);
  if (start < 0) return '';
  final bodyStart = sql.indexOf(r'as $$', start);
  if (bodyStart < 0) return '';
  final end = sql.indexOf(r'$$;', bodyStart + r'as $$'.length);
  if (end < 0) return '';
  return sql.substring(bodyStart + r'as $$'.length, end);
}

void main() {
  final migration166 =
      File('../db/migrations/166_recruitment_referrals.sql').readAsStringSync();
  final sql = _compactSql(migration166);
  final auditFixMigration = File(
    '../db/migrations/169_recruitment_referral_audit_fix.sql',
  ).readAsStringSync();
  final auditFixSql = _compactSql(auditFixMigration);

  group('F13 referral schema source contract (NOT RUN)', () {
    test('one referral per company, request, and stable candidate identity', () {
      expect(sql, contains('create table hr.recruitment_referral'));
      expect(
        sql,
        matches(RegExp(
          r'unique\s*\(\s*company_id\s*,\s*request_id\s*,\s*candidate_identity_id\s*\)',
        )),
      );
      expect(sql, contains('foreign key(company_id,request_id)'));
      expect(sql, contains('references hr.recruitment_request(company_id,id)'));
      expect(sql, contains('foreign key(company_id,candidate_identity_id)'));
      expect(
        sql,
        contains(
          'references hr.recruitment_candidate_identity(company_id,candidate_identity_id)',
        ),
      );
      expect(sql, contains('foreign key(company_id,candidate_identity_id,consent_id)'));
      expect(
        sql,
        matches(RegExp(
          r'references hr\.recruitment_candidate_consent\s*\(\s*company_id\s*,\s*candidate_identity_id\s*,\s*consent_id\s*\)',
        )),
      );
      expect(sql, contains('foreign key(company_id,referrer_employee_id)'));
      expect(sql, contains('references hr.employee(company_id,id)'));
      expect(sql, contains('foreign key(company_id,created_by)'));
      expect(sql, contains('foreign key(company_id,updated_by)'));
      expect(sql, contains('references hr.membership(company_id,user_id)'));
    });

    test('candidate identity stays company-scoped and contains no candidate PII', () {
      expect(sql, contains('candidate_identity_id uuid not null'));
      expect(sql, contains('consent_id uuid not null'));
      expect(sql, isNot(contains('candidate_name')));
      expect(sql, isNot(contains('candidate_email')));
      expect(sql, isNot(contains('candidate_phone')));
      expect(sql, isNot(contains('candidate_address')));
      expect(sql, isNot(contains('candidate_national_id')));
      expect(sql, isNot(contains('resume')));
      expect(sql, isNot(contains('raw_reference')));
      expect(sql, isNot(contains('raw_token')));
      expect(sql, isNot(contains('token_digest')));
    });

    test('referral lifecycle is constrained and referrers cannot review themselves', () {
      expect(
        sql,
        contains(
          "check (status in ('submitted','under_review','accepted','rejected','withdrawn'))",
        ),
      );
      expect(sql, contains('version integer not null'));
      expect(sql, contains('check (version > 0)'));
      expect(
        sql,
        contains(
          "(old.status='submitted' and new.status in ('under_review','withdrawn'))",
        ),
      );
      expect(
        sql,
        contains(
          "(old.status='under_review' and new.status in ('accepted','rejected'))",
        ),
      );

      final selfReviewStart = sql.indexOf(
        "if new.status in ('under_review','accepted','rejected') and (",
      );
      final selfReviewEnd = sql.indexOf(
        "raise exception 'a referrer cannot review or decide their own referral'",
        selfReviewStart,
      );
      expect(selfReviewStart, isNonNegative);
      expect(selfReviewEnd, greaterThan(selfReviewStart));
      final selfReviewGuard = sql.substring(selfReviewStart, selfReviewEnd);
      expect(selfReviewGuard, contains('actor=old.created_by or exists'));
      expect(selfReviewGuard, contains('b.company_id=old.company_id'));
      expect(selfReviewGuard, contains('b.employee_id=old.referrer_employee_id'));
      expect(selfReviewGuard, contains("b.user_id=actor and b.status='active'"));

      final withdrawalStart = sql.indexOf(
        "if new.status='withdrawn' and not exists (",
      );
      final withdrawalEnd = sql.indexOf(
        "raise exception 'only the active referrer may withdraw a submitted referral'",
        withdrawalStart,
      );
      expect(withdrawalStart, isNonNegative);
      expect(withdrawalEnd, greaterThan(withdrawalStart));
      final withdrawalGuard = sql.substring(withdrawalStart, withdrawalEnd);
      expect(withdrawalGuard, contains('b.employee_id=old.referrer_employee_id'));
      expect(withdrawalGuard, contains("b.user_id=actor and b.status='active'"));
    });

    test('versioned audit events are company-bound and append-only', () {
      expect(sql, contains('create table hr.recruitment_referral_event'));
      expect(sql, contains('unique(company_id,referral_id,version)'));
      expect(sql, contains('unique(company_id,referral_id,operation_id)'));
      expect(sql, contains('foreign key(company_id,referral_id)'));
      expect(
        sql,
        contains(
          'references hr.recruitment_referral(company_id,referral_id)',
        ),
      );

      expect(
        sql,
        contains(
          'create trigger recruitment_referral_event_append_only before update or delete or truncate on hr.recruitment_referral_event for each statement execute function hr.guard_recruitment_referral_event_append_only()',
        ),
      );
      final appendOnlyBody = _functionBody(
        sql,
        'create function hr.guard_recruitment_referral_event_append_only()',
      );
      expect(appendOnlyBody, contains('raise exception'));
    });

    test('the audit fix writes only after the referral parent row exists', () {
      final beforeGuard = _functionBody(
        auditFixSql,
        'create or replace function hr.guard_recruitment_referral()',
      );
      expect(beforeGuard, isNotEmpty);
      expect(
        beforeGuard,
        isNot(contains('insert into hr.recruitment_referral_event(')),
      );
      expect(
        auditFixSql,
        contains(
          'create trigger recruitment_referral_guard before insert or update or delete on hr.recruitment_referral for each row execute function hr.guard_recruitment_referral()',
        ),
      );

      final auditFunction = _functionBody(
        auditFixSql,
        'create function hr.audit_recruitment_referral_after_write()',
      );
      expect(auditFunction, isNotEmpty);
      expect(
        auditFunction,
        contains('insert into hr.recruitment_referral_event('),
      );
      expect(auditFunction, contains('new.company_id'));
      expect(auditFunction, contains('new.referral_id'));
      expect(auditFunction, contains('new.version'));
      expect(auditFunction, contains('new.updated_by'));
      expect(auditFunction, contains('new.last_operation'));
      expect(
        auditFixSql,
        contains(
          'create trigger recruitment_referral_audit_after_write after insert or update on hr.recruitment_referral for each row execute function hr.audit_recruitment_referral_after_write()',
        ),
      );
    });

    test('referral tables have table-specific fail-closed RLS policies', () {
      for (final table in [
        'hr.recruitment_referral',
        'hr.recruitment_referral_event',
      ]) {
        expect(sql, contains('alter table $table enable row level security'));
        expect(sql, contains('alter table $table force row level security'));
        final policyName = table.endsWith('_event')
            ? 'recruitment_referral_event_activation_gate'
            : 'recruitment_referral_activation_gate';
        expect(
          sql,
          contains(
            'create policy $policyName on $table as restrictive for all using (false) with check (false)',
          ),
        );
        expect(
          sql,
          matches(RegExp(
            'revoke all privileges on table ${RegExp.escape(table)} from public\\s*,\\s*hr_app',
          )),
        );
      }
      expect(sql, isNot(contains('grant select')));
      expect(sql, isNot(contains('grant insert')));
      expect(sql, isNot(contains('insert into hr.recruitment_referral(')));
    });

    test('the audit fix leaves activation policies, grants, and RLS unchanged', () {
      expect(
        auditFixSql,
        isNot(matches(RegExp(
          r'create\s+policy\s+\w+\s+on\s+hr\.recruitment_referral(?:_event)?\b',
        ))),
      );
      expect(
        auditFixSql,
        isNot(contains('create policy recruitment_referral_activation_gate')),
      );
      expect(
        auditFixSql,
        isNot(contains('create policy recruitment_referral_event_activation_gate')),
      );
      expect(
        auditFixSql,
        isNot(matches(RegExp(
          r'grant\s+[^;]+\s+on\s+(table\s+)?hr\.recruitment_referral(?:_event)?\b',
        ))),
      );
      expect(
        auditFixSql,
        isNot(matches(RegExp(
          r'alter\s+table\s+hr\.recruitment_referral(?:_event)?\s+(?:enable|disable|force|no force)\s+row level security',
        ))),
      );
    });

    test('the migration defines no retention duration or destructive cleanup', () {
      expect(sql, isNot(contains('retention_period')));
      expect(sql, isNot(contains('delete from hr.recruitment_referral')));
      expect(sql, isNot(contains('delete from hr.recruitment_referral_event')));
      expect(sql, isNot(contains('drop table hr.recruitment_referral')));
    });
  });
}
