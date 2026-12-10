import 'dart:io';
import 'package:test/test.dart';

// Source contract only. Requires migrations 165, 166 and 167 integrated in order.
String migration(String name) =>
    File('../db/migrations/$name').readAsStringSync();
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
      for (final (policy, permission) in [
        (insert, 'create'), (review, 'review'),
        (decide, 'decide'), (withdraw, 'withdraw'),
      ]) {
        expect(policy, contains('hr.recruitment_request_has_access('));
        expect(policy, contains("company_id,request_id,'recruitment.referral.$permission'"));
      }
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

    test('privacy gates are restrictive and no direct access is granted', () {
      for (final table in ['recruitment_referral', 'recruitment_referral_event']) {
        expect(schema, contains('ALTER TABLE hr.$table ENABLE ROW LEVEL SECURITY'));
        expect(schema, contains('ALTER TABLE hr.$table FORCE ROW LEVEL SECURITY'));
        expect(schema, contains('ON hr.$table AS RESTRICTIVE\n  FOR ALL USING (false) WITH CHECK (false)'));
        expect(security, contains('REVOKE ALL PRIVILEGES ON TABLE hr.$table FROM PUBLIC,hr_app'));
      }
      for (final table in ['recruitment_candidate_identity',
        'recruitment_candidate_consent', 'recruitment_candidate_identity_reference']) {
        expect(identity, contains('ALTER TABLE hr.$table FORCE ROW LEVEL SECURITY'));
        expect(identity, contains('ON hr.$table AS RESTRICTIVE\n  FOR ALL USING (false) WITH CHECK (false)'));
      }
      expect(security, isNot(matches(RegExp(r'^\s*GRANT\s', multiLine: true, caseSensitive: false))));
      expect(security, isNot(matches(RegExp(r'FOR\s+SELECT', caseSensitive: false))));
      expect(security, isNot(matches(RegExp(r'\bDROP\s+POLICY\b', caseSensitive: false))));
    });

    test('same-company identity, unique referral and append-only audit remain required', () {
      expect(schema, contains('UNIQUE(company_id,request_id,candidate_identity_id)'));
      expect(schema, contains('FOREIGN KEY(company_id,request_id)'));
      expect(schema, contains('FOREIGN KEY(company_id,candidate_identity_id,consent_id)'));
      expect(schema, contains('FOREIGN KEY(company_id,referrer_employee_id)'));
      expect(schema, contains('UNIQUE(company_id,referral_id,version)'));
      expect(schema, contains('UNIQUE(company_id,referral_id,operation_id)'));
      expect(schema, contains('BEFORE UPDATE OR DELETE OR TRUNCATE ON hr.recruitment_referral_event'));
      expect(schema, contains('b.user_id=actor AND b.status=\'active\''));
      expect(schema, contains("request_status IS DISTINCT FROM 'approved'"));
      expect(schema, contains('NEW.version<>OLD.version+1'));
    });
  });
}
