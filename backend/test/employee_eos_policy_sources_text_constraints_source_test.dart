import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File(
    '../db/migrations/147_eos_policy_source_text_constraints.sql',
  ).readAsStringSync();
  final schema = File(
    '../db/migrations/121_employee_eos_policy_source_versions.sql',
  ).readAsStringSync();
  final request = File(
    'lib/src/infrastructure/employee_eos_policy_sources_request.dart',
  ).readAsStringSync();

  group('F41 EOS source text constraint source coverage (NOT RUN)', () {
    test('database rejects control characters on the direct-write metadata path', () {
      expect(
        migration,
        contains('employee_eos_policy_source_title_no_controls'),
      );
      expect(migration, contains("CHECK (source_title !~ '[[:cntrl:]]') NOT VALID"));
      expect(
        migration,
        contains('employee_eos_policy_jurisdiction_no_controls'),
      );
      expect(
        migration,
        contains("CHECK (jurisdiction_reference !~ '[[:cntrl:]]') NOT VALID"),
      );
      expect(migration, contains('ALTER TABLE hr.employee_eos_policy_source_version'));
      expect(schema, contains("source_reference !~ '[[:cntrl:]]'"));
      expect(migration, isNot(contains('UPDATE hr.employee_eos_policy_source_version')));
      expect(migration, isNot(contains('DROP CONSTRAINT')));
    });

    test('API metadata parser rejects the same ASCII control range', () {
      expect(
        request,
        contains(r"value.contains(RegExp(r'[\x00-\x1F\x7F]'))"),
      );
      expect(request, contains('source_title'));
      expect(request, contains('jurisdiction_reference'));
      expect(request, contains('source_reference'));
    });
  });
}
