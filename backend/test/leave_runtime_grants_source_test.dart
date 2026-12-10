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
  });
}
