import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration =
      File('../db/migrations/165_candidate_identity_consent.sql')
          .readAsStringSync();

  group('F10 candidate identity and consent schema source contract (NOT RUN)', () {
    test('identity is a stable opaque UUID scoped by company', () {
      expect(migration, contains('CREATE TABLE hr.recruitment_candidate_identity'));
      expect(migration, contains('candidate_identity_id uuid PRIMARY KEY'));
      expect(migration, contains('company_id uuid NOT NULL'));
      expect(migration, contains('created_at'));
      expect(migration, contains('UNIQUE(company_id,candidate_identity_id)'));
      expect(migration, contains('REFERENCES hr.company(id)'));
      expect(migration, contains('gen_random_uuid()'));
    });

    test('consent records are bound to the same company and identity', () {
      expect(migration, contains('CREATE TABLE hr.recruitment_candidate_consent'));
      expect(migration, contains('consent_id uuid PRIMARY KEY'));
      expect(migration, contains('consent_version'));
      expect(migration, contains('accepted_at'));
      expect(migration, contains('recorded_at'));
      expect(migration, contains('FOREIGN KEY(company_id,candidate_identity_id)'));
      expect(migration, contains('REFERENCES hr.recruitment_candidate_identity'));
      expect(migration, contains('UNIQUE(company_id,candidate_identity_id,consent_id)'));
    });

    test('one-use identity references persist only a scoped digest', () {
      expect(migration, contains('CREATE TABLE hr.recruitment_candidate_identity_reference'));
      expect(migration, contains('reference_id uuid PRIMARY KEY'));
      expect(migration, contains('reference_digest'));
      expect(migration, contains("'^[a-f0-9]{64}$'"));
      expect(migration, contains('reference_digest text NOT NULL UNIQUE'));
      expect(migration, contains('issued_at'));
      expect(migration, contains('consumed_at'));
      expect(migration, contains('consent_id'));
      expect(migration, contains('FOREIGN KEY(company_id,candidate_identity_id,consent_id)'));
      expect(migration, contains('UNIQUE(reference_digest)'));
      expect(migration, isNot(contains('raw_token')));
      expect(migration, isNot(contains('reference_token')));
    });

    test('schema does not store candidate personal data or matching keys', () {
      expect(migration, isNot(contains('candidate_name')));
      expect(migration, isNot(contains('candidate_email')));
      expect(migration, isNot(contains('candidate_phone')));
      expect(migration, isNot(contains('candidate_address')));
      expect(migration, isNot(contains('resume')));
      expect(migration, isNot(contains('government_id')));
      expect(migration, isNot(contains('normalized_email')));
      expect(migration, isNot(contains('normalized_phone')));
    });

    test('identity uniqueness is enforced without PII-based deduplication', () {
      expect(migration, contains('UNIQUE(company_id,candidate_identity_id)'));
      expect(migration, isNot(contains('UNIQUE(company_id,candidate_email')));
      expect(migration, isNot(contains('UNIQUE(company_id,candidate_phone')));
    });

    test('consent history is append-only and cannot be deleted', () {
      expect(migration, contains('candidate consent is append-only'));
      expect(migration, contains('candidate identity is immutable'));
      expect(migration, contains('ENABLE ROW LEVEL SECURITY'));
    });

    test('identity reference consumption is a one-way single-use transition', () {
      expect(migration, contains('candidate reference may only be consumed once'));
      expect(migration, contains("IF TG_OP='DELETE' THEN"));
      expect(migration, contains('OLD.consumed_at IS NULL'));
      expect(migration, contains('NEW.consumed_at IS NOT NULL'));
      expect(migration, contains('NEW.reference_digest=OLD.reference_digest'));
      expect(migration, contains('NEW.company_id=OLD.company_id'));
      expect(migration, contains('NEW.candidate_identity_id=OLD.candidate_identity_id'));
      expect(migration, contains('NEW.consent_id=OLD.consent_id'));
      expect(migration, contains('NEW.issued_at=OLD.issued_at'));
    });

    test('candidate intake remains closed pending owner consent configuration', () {
      expect(migration, contains('FORCE ROW LEVEL SECURITY'));
      expect(migration, contains('REVOKE ALL PRIVILEGES'));
      expect(migration, isNot(contains('GRANT INSERT')));
      expect(migration, contains('AS RESTRICTIVE'));
      expect(migration, contains('FOR ALL USING (false) WITH CHECK (false)'));
      expect(migration, isNot(contains('CREATE TABLE hr.recruitment_candidate_profile')));
      expect(migration, isNot(contains('CREATE FUNCTION hr.submit_candidate_profile')));
      expect(migration, isNot(contains('INSERT INTO hr.recruitment_candidate_profile')));
      expect(migration, isNot(contains('interval')));
    });
  });
}
