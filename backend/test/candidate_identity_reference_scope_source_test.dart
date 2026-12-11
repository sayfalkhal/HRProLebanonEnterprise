import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration =
      File('../db/migrations/170_candidate_identity_reference_scope.sql')
          .readAsStringSync();
  final sql = migration
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('--'))
      .join('\n');

  group('F10/F13 candidate identity reference scope source contract (NOT RUN)', () {
    test('scope is added to the existing reference row, one-to-one', () {
      expect(migration, contains(
        'ALTER TABLE hr.recruitment_candidate_identity_reference',
      ));
      expect(migration, contains('ADD COLUMN request_id uuid'));
      expect(migration, contains('ADD COLUMN purpose_key text'));
      expect(migration, contains('ADD COLUMN operation_id uuid'));
      expect(migration, isNot(contains(
        'CREATE TABLE hr.recruitment_candidate_identity_reference_scope',
      )));
    });

    test('NOT VALID scope check requires complete nonempty canonical values', () {
      expect(RegExp(
        r'ADD\s+CONSTRAINT\s+recruitment_candidate_identity_reference_scope_required\s+'
        r'CHECK\s*\(\s*request_id\s+IS\s+NOT\s+NULL\s+AND\s+'
        r'purpose_key\s+IS\s+NOT\s+NULL\s+AND\s+'
        r"purpose_key\s*<>\s*''\s+AND\s+"
        r'purpose_key\s*=\s*btrim\(purpose_key\)\s+AND\s+'
        r'operation_id\s+IS\s+NOT\s+NULL\s*\)\s+NOT\s+VALID',
        caseSensitive: false,
      ).hasMatch(sql), isTrue);
      expect(RegExp(
        r'purpose_key\s+[^,\n]*\bCHECK\s*\([^)]*\bIN\s*\(',
        caseSensitive: false,
      ).hasMatch(sql), isFalse,
        reason: 'purpose_key has no invented legal-purpose enum',
      );
    });

    test('request is company-bound by a composite NOT VALID foreign key', () {
      expect(RegExp(
        r'FOREIGN\s+KEY\s*\(\s*company_id\s*,\s*request_id\s*\)\s+'
        r'REFERENCES\s+hr\.recruitment_request\s*\(\s*company_id\s*,\s*id\s*\)\s+NOT\s+VALID',
        caseSensitive: false,
      ).hasMatch(sql), isTrue);
    });

    test('operation id is required and unique within the company', () {
      expect(sql, contains('UNIQUE(company_id,operation_id)'));
      expect(sql, contains('operation_id uuid'));
    });

    test('scope binding fields cannot change on update', () {
      expect(sql, contains(
        'BEFORE UPDATE ON hr.recruitment_candidate_identity_reference',
      ));
      expect(sql, contains('guard_recruitment_candidate_identity_reference_scope()'));
      for (final field in ['request_id', 'purpose_key', 'operation_id']) {
        expect(sql, contains('NEW.$field IS DISTINCT FROM OLD.$field'));
      }
      expect(sql, contains(
        'REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_identity_reference_scope()\n'
        '  FROM PUBLIC,hr_app;',
      ));
    });

    test('existing reference privacy gates are not weakened', () {
      expect(RegExp(
        r'ALTER\s+TABLE\s+hr\.recruitment_candidate_identity_reference\s+'
        r'(?:DISABLE\s+ROW\s+LEVEL\s+SECURITY|NO\s+FORCE\s+ROW\s+LEVEL\s+SECURITY)',
        caseSensitive: false,
      ).hasMatch(sql), isFalse);
      expect(RegExp(
        r'(?:DROP|ALTER)\s+POLICY\b[^;]*\bON\s+hr\.recruitment_candidate_identity_reference',
        caseSensitive: false,
      ).hasMatch(sql), isFalse);
      expect(RegExp(
        r'GRANT\b[^;]*\bON\s+(?:TABLE\s+)?hr\.recruitment_candidate_identity_reference\b'
        r'[^;]*\bTO\b[^;]*\b(?:PUBLIC|hr_app)\b[^;]*;',
        caseSensitive: false,
      ).hasMatch(sql), isFalse);
    });

    test('migration does not add a resolver function or store PII or raw tokens', () {
      expect(RegExp(
        r'CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+hr\.[\w.]*\b(?:issue|resolve|consume)\w*\s*\(',
        caseSensitive: false,
      ).hasMatch(sql), isFalse);
      for (final forbidden in [
        'candidate_name',
        'candidate_email',
        'candidate_phone',
        'candidate_address',
        'resume',
        'government_id',
        'raw_token',
        'reference_token',
      ]) {
        expect(sql, isNot(contains(forbidden)));
      }
    });

    test('migration adds no expiry, purge, or retention SQL', () {
      expect(RegExp(
        r'\b(?:expires?_at|expiry_\w+|purge\w*)\b',
        caseSensitive: false,
      ).hasMatch(sql), isFalse);
    });
  });
}
