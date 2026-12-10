import 'dart:io';

import 'package:test/test.dart';

String compactWhitespace(String source) =>
    source.replaceAll(RegExp(r'\s+'), ' ');

void expectInOrder(String source, List<String> markers) {
  var offset = 0;
  for (final marker in markers) {
    final index = source.indexOf(marker, offset);
    expect(index, isNonNegative, reason: 'Missing ordered source marker: $marker');
    offset = index + marker.length;
  }
}

void main() {
  final installer = File('../deploy/host/Install-Host.ps1').readAsStringSync();
  final grants = compactWhitespace(
    File('../deploy/host/grant-runtime-role.sql').readAsStringSync(),
  );
  final reconciliationMigration = compactWhitespace(
    File('../db/migrations/162_leave_carryover_reconciliation.sql')
        .readAsStringSync(),
  );
  final policyValidationMigration = compactWhitespace(
    File('../db/migrations/163_leave_balance_policy_validation.sql')
        .readAsStringSync(),
  );
  final devDb = File('../tools/start-dev-db.ps1').readAsStringSync();

  group('fresh install runtime grants source contract', () {
    test('host role exists before migration-time grants and final grants follow migrations', () {
      expectInOrder(installer, [
        'CREATE DATABASE hrpro',
        'CREATE TABLE public.hr_schema_migration',
        'CREATE ROLE hrpro_api LOGIN',
        'foreach ($migration in $migrations)',
        '--single-transaction',
        "'-f',$grantSql",
      ]);
      expect(installer, contains('NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS'));
      expect(installer, contains('Invalid generated database credential'));
    });

    test('development role exists before migrations and runtime grants are applied after', () {
      expectInOrder(devDb, [
        "CREATE TABLE IF NOT EXISTS public.hr_schema_migration",
        "rolname='hr_dev_api'",
        'CREATE ROLE hr_dev_api LOGIN',
        'foreach ($file in $files)',
        '--single-transaction',
        'GRANT SELECT',
      ]);
      expect(devDb, contains('NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS'));
      expect(devDb, contains('Invalid development credential file format'));
    });

    test('leave ledgers and reversal proof have least-privilege runtime grants', () {
      expect(grants, matches(RegExp(
        r'GRANT\s+SELECT\s*,\s*INSERT\s+ON\s+hr\.employee_leave_consumption_ledger\s+TO\s+hrpro_api',
        caseSensitive: false,
      )));
      expect(grants, matches(RegExp(
        r'GRANT\s+SELECT\s*,\s*INSERT\s+ON\s+hr\.employee_leave_balance_debit_link\s+TO\s+hrpro_api',
        caseSensitive: false,
      )));
      expect(grants, matches(RegExp(
        r'GRANT\s+SELECT\s*,\s*INSERT\s+ON\s+hr\.employee_leave_balance_lot_allocation_reversal\s+TO\s+hrpro_api',
        caseSensitive: false,
      )));
      expect(grants, matches(RegExp(
        r'GRANT\s+SELECT\s+ON\s+hr\.employee_leave_balance_lot_allocation_net\s+TO\s+hrpro_api',
        caseSensitive: false,
      )));
      expect(grants, matches(RegExp(
        r'GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+hr\.leave_approval_is_non_consuming\s*\(',
        caseSensitive: false,
      )));
      expect(grants, matches(RegExp(
        r'REVOKE\s+UPDATE\s*,\s*DELETE\s+ON\s+hr\.employee_leave_consumption_ledger\s+FROM\s+hrpro_api',
        caseSensitive: false,
      )));
      expect(grants, matches(RegExp(
        r'REVOKE\s+UPDATE\s*,\s*DELETE\s+ON\s+hr\.employee_leave_balance_debit_link\s+FROM\s+hrpro_api',
        caseSensitive: false,
      )));
      expect(grants, matches(RegExp(
        r'REVOKE\s+UPDATE\s*,\s*DELETE\s+ON\s+hr\.employee_leave_balance_lot_allocation_reversal\s+FROM\s+hrpro_api',
        caseSensitive: false,
      )));
    });

    test('does not grant PUBLIC access or create placeholder runtime accounts', () {
      expect(grants, isNot(matches(RegExp(r'\bGRANT\b[^;]*\bTO\s+PUBLIC\b'))));
      final createdRoles = RegExp(
        r'CREATE\s+ROLE\s+([a-zA-Z0-9_]+)',
        caseSensitive: false,
      ).allMatches(installer).map((match) => match.group(1)).toList();
      final devCreatedRoles = RegExp(
        r'CREATE\s+ROLE\s+([a-zA-Z0-9_]+)',
        caseSensitive: false,
      ).allMatches(devDb).map((match) => match.group(1)).toList();
      expect(createdRoles, contains('hrpro_api'));
      expect(devCreatedRoles, contains('hr_dev_api'));
      expect(createdRoles, everyElement('hrpro_api'));
      expect(devCreatedRoles, everyElement('hr_dev_api'));
      expect(createdRoles, isNot(contains('hrpro_placeholder')));
      expect(devCreatedRoles, isNot(contains('hr_dev_placeholder')));
      expect(installer.toUpperCase(), isNot(contains('CREATE USER')));
      expect(devDb.toUpperCase(), isNot(contains('CREATE USER')));
    });

    test('migration 162 replaces only guarded reversal checks with a scoped lock', () {
      expectInOrder(reconciliationMigration, [
        'CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_reversal()',
        'CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_allocation_reversal()',
      ]);
      expect(reconciliationMigration, contains(
        'The existing deferred checkpoint\'s equation remains unchanged'));
      expect(reconciliationMigration, isNot(contains(
        'CREATE OR REPLACE FUNCTION hr.check_employee_leave_balance_reversal()')));
      expect(reconciliationMigration, contains('pg_advisory_xact_lock(hashtextextended('));
      expect(reconciliationMigration, contains("NEW.company_id::text||':'||NEW.employee_id::text||':'||NEW.leave_type"));
      expect(reconciliationMigration, contains('employee_leave_balance_lot_allocation_net'));
      expect(reconciliationMigration, contains('restored_amount'));
      expect(reconciliationMigration, contains(
        'employee_leave_balance_lot_allocation_reversal_restored_amount_check'));
      expect(reconciliationMigration, contains('restored_amount>=0 AND restored_amount<=amount'));
      expect(reconciliationMigration, contains('restored_amount=trunc(restored_amount,6)'));
      expect(reconciliationMigration.toUpperCase(), isNot(contains('CREATE ROLE')));
      expect(reconciliationMigration, isNot(matches(RegExp(
        r'\bGRANT\b[^;]*\bTO\s+PUBLIC\b',
        caseSensitive: false,
      ))));
      expect(reconciliationMigration, isNot(matches(RegExp(
        r'\bUPDATE\s+hr\.employee_leave_balance_ledger\b',
        caseSensitive: false,
      ))));
      expect(reconciliationMigration, isNot(matches(RegExp(
        r'\bDELETE\s+FROM\s+hr\.employee_leave_balance_ledger\b',
        caseSensitive: false,
      ))));
      expect(grants, contains('hr.employee_leave_balance_debit_link'));
      expect(grants, contains('hr.employee_leave_balance_lot_allocation_reversal'));
      expect(grants, contains('hr.employee_leave_balance_lot_allocation_net'));
      expect(grants, isNot(matches(RegExp(
        r'GRANT\s+EXECUTE\s+ON\s+FUNCTION\s+hr\.(guard_employee_leave_balance_reversal|guard_employee_leave_balance_allocation_reversal)\s*\(',
        caseSensitive: false,
      ))));
      expect(reconciliationMigration, contains(
        'REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_reversal() FROM PUBLIC'));
      expect(reconciliationMigration, contains(
        'REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_allocation_reversal() FROM PUBLIC'));
    });

    test('migration 163 adds policy validation without widening runtime grants', () {
      expectInOrder(policyValidationMigration, [
        'CREATE OR REPLACE FUNCTION hr.leave_balance_policy_has_exact_keys',
        'CREATE OR REPLACE FUNCTION hr.leave_balance_policy_is_canonical',
        'ALTER TABLE hr.company_leave_balance_policy',
        'ADD CONSTRAINT company_leave_balance_policy_configuration_canonical',
        'NOT VALID',
      ]);
      expect(policyValidationMigration, contains(
        'CHECK (hr.leave_balance_policy_is_canonical(configuration,effective_from))',
      ));
      expect(policyValidationMigration, isNot(matches(RegExp(
        r'\bGRANT\b[^;]*\bTO\s+PUBLIC\b',
        caseSensitive: false,
      ))));
      expect(policyValidationMigration.toUpperCase(), isNot(contains('CREATE ROLE')));
      expect(policyValidationMigration.toUpperCase(), isNot(contains('GRANT ')));
    });
  });
}

