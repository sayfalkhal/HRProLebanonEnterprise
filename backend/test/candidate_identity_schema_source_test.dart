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

    test('each identity table has an explicit forced RLS deny gate', () {
      const tables = [
        'recruitment_candidate_identity',
        'recruitment_candidate_consent',
        'recruitment_candidate_identity_reference',
      ];
      for (final table in tables) {
        expect(
          RegExp(
            'ALTER\\s+TABLE\\s+hr\\.$table\\s+ENABLE\\s+ROW\\s+LEVEL\\s+SECURITY\\s*;',
            caseSensitive: false,
          ).hasMatch(migration),
          isTrue,
          reason: '$table must enable RLS',
        );
        expect(
          RegExp(
            'ALTER\\s+TABLE\\s+hr\\.$table\\s+FORCE\\s+ROW\\s+LEVEL\\s+SECURITY\\s*;',
            caseSensitive: false,
          ).hasMatch(migration),
          isTrue,
          reason: '$table must force RLS',
        );
        // No TO clause is intentional: PostgreSQL defaults policy roles to PUBLIC.
        expect(
          RegExp(
            'CREATE\\s+POLICY\\s+\\w+\\s+ON\\s+hr\\.$table\\s+'
            'AS\\s+RESTRICTIVE\\s+FOR\\s+ALL\\s+'
            'USING\\s*\\(\\s*false\\s*\\)\\s+'
            'WITH\\s+CHECK\\s*\\(\\s*false\\s*\\)\\s*;',
            caseSensitive: false,
          ).hasMatch(migration),
          isTrue,
          reason: '$table must have a restrictive deny-all policy',
        );
        expect(
          RegExp(
            'REVOKE\\s+ALL(?:\\s+PRIVILEGES)?\\s+ON\\s+(?:TABLE\\s+)?'
            'hr\\.$table\\s+FROM\\s+PUBLIC\\s*,\\s*hr_app\\s*;',
            caseSensitive: false,
          ).hasMatch(migration),
          isTrue,
          reason: '$table must revoke PUBLIC and hr_app privileges',
        );
        expect(
          RegExp(
            'GRANT\\b[^;]*\\bON\\s+(?:TABLE\\s+)?hr\\.$table\\b'
            '[^;]*\\bTO\\b[^;]*\\bhr_app\\b[^;]*;',
            caseSensitive: false,
          ).hasMatch(migration),
          isFalse,
          reason: '$table must not grant privileges to hr_app',
        );
      }
    });

    test('identity reference is not bound to an F13 request, purpose or operation', () {
      final referenceTableStart = migration.indexOf(
        'CREATE TABLE hr.recruitment_candidate_identity_reference (',
      );
      expect(referenceTableStart, isNonNegative);
      final referenceTableEnd = migration.indexOf('\n);', referenceTableStart);
      expect(referenceTableEnd, greaterThan(referenceTableStart));
      final referenceTable = migration.substring(
        referenceTableStart,
        referenceTableEnd,
      );

      expect(
        RegExp(r'\brequest_id\b', caseSensitive: false)
            .hasMatch(referenceTable),
        isFalse,
      );
      expect(
        RegExp(r'\bpurpose(?:_\w+)?\b', caseSensitive: false)
            .hasMatch(referenceTable),
        isFalse,
      );
      expect(
        RegExp(r'\boperation(?:_\w+)?\b', caseSensitive: false)
            .hasMatch(referenceTable),
        isFalse,
      );

      // A one-use state trigger is not a server-side resolver/consumer.
      expect(
        RegExp(
          r'CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+'
          r'hr\.[\w.]*\b(?:resolve|consume)\w*\s*\(',
          caseSensitive: false,
        ).hasMatch(migration),
        isFalse,
      );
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
