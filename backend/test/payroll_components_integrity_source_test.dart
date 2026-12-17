import 'dart:io';

import 'package:test/test.dart';

String _between(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source section: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final request = File('lib/src/infrastructure/payroll_request.dart')
      .readAsStringSync();
  final payroll = File('lib/src/data/payroll_runs.dart').readAsStringSync();
  final commissionMigration = File('../db/migrations/063_payroll_commissions.sql')
      .readAsStringSync();
  final bonusMigration = File('../db/migrations/066_payroll_bonuses.sql')
      .readAsStringSync();
  final incentiveMigration = File('../db/migrations/067_payroll_incentives.sql')
      .readAsStringSync();
  final earningMigration = File('../db/migrations/068_payroll_custom_earnings.sql')
      .readAsStringSync();
  final legalDeductionMigration = File(
    '../db/migrations/077_payroll_approved_legal_deductions.sql',
  ).readAsStringSync();
  final customDeductionMigration = File(
    '../db/migrations/079_payroll_custom_deductions.sql',
  ).readAsStringSync();

  final componentImports = [
    _between(
      payroll,
      'Future<Map<String, dynamic>> importCommissions({',
      'Future<Map<String, dynamic>> importBonuses({',
    ),
    _between(
      payroll,
      'Future<Map<String, dynamic>> importBonuses({',
      'Future<Map<String, dynamic>> importIncentives({',
    ),
    _between(
      payroll,
      'Future<Map<String, dynamic>> importIncentives({',
      'Future<Map<String, dynamic>> importCustomEarnings({',
    ),
    _between(
      payroll,
      'Future<Map<String, dynamic>> importCustomEarnings({',
      'Future<Map<String, dynamic>> importApprovedLegalDeductions({',
    ),
    _between(
      payroll,
      'Future<Map<String, dynamic>> importApprovedLegalDeductions({',
      'Future<Map<String, dynamic>> importCustomDeductions({',
    ),
    _between(
      payroll,
      'Future<Map<String, dynamic>> importCustomDeductions({',
      'Future<Map<String, dynamic>> calculateDraftRun({',
    ),
  ];
  final componentHistory = _between(
    payroll,
    'final commissionRows = await tx.execute(',
    'final correctionRows = await tx.execute(',
  );
  final importsRoute = _between(
    request,
    "action == 'commissions'",
    "action == 'revalidate'",
  );
  final componentBatchRoutes = [
    _between(request, "action == 'commissions'", "action == 'bonuses'"),
    _between(request, "action == 'bonuses'", "action == 'incentives'"),
    _between(request, "action == 'incentives'", "action == 'custom-earnings'"),
    _between(request, "action == 'custom-earnings'", "action == 'revalidate'"),
    _between(
      request,
      "action == 'approved-legal-deductions'",
      "action == 'custom-deductions'",
    ),
    _between(request, "action == 'custom-deductions'", "action == 'corrections'"),
  ];
  final approvedLegalDeductionRoute = _between(
    request,
    "action == 'approved-legal-deductions'",
    "action == 'custom-deductions'",
  );
  final taxFxRatesHandler = _between(
    request,
    'Future<bool> _handlePayrollTaxFxRates(',
    'Future<bool> _handleNssfDeductionPolicies(',
  );
  final strictDateParser = _between(
    request,
    'String _date(Object? value) {',
    'Uri? _httpsUri(',
  );
  final httpsUrlValidator = _between(
    request,
    'Uri? _httpsUri(',
    'Future<Map<String, dynamic>> _body(',
  );
  final migrations = [
    commissionMigration,
    bonusMigration,
    incentiveMigration,
    earningMigration,
    legalDeductionMigration,
    customDeductionMigration,
  ];

  group('T057 payroll component source invariants (NOT RUN)', () {
    test('request accepts supported component inputs and rejects invalid amounts', () {
      expect(request, contains('commissions|bonuses|incentives|custom-earnings'));
      expect(importsRoute, contains("final currency = raw['currency']"));
      expect(importsRoute, contains("final amount = raw['amount_minor']"));
      expect(importsRoute, contains("RegExp(r'^[A-Za-z]{3}$')"));
      expect(importsRoute, contains("parsedAmount <= BigInt.zero"));
      expect(importsRoute, contains("parsedAmount > BigInt.parse('9223372036854775807')"));
      expect(importsRoute, contains("final reason = raw['reason']"));
      expect(importsRoute, contains("final earningName = raw['earning_name']"));
      expect(importsRoute, contains("final reference = raw['external_reference']"));
      expect(importsRoute, contains('reference.contains('));
      expect(importsRoute, contains(r"RegExp(r'[\x00-\x1f\x7f]')"));
      expect(importsRoute, isNot(contains("raw['effective_from']")));
      for (final route in componentBatchRoutes) {
        expect(route, contains('rawEntries.length > 500'));
        expect(route, contains('between 1 and 500'));
      }
    });

    test('legal evidence requires a real reviewed date and safe HTTPS source', () {
      expect(
        approvedLegalDeductionRoute,
        contains('parsedUrl = sourceUrl is String'),
      );
      expect(approvedLegalDeductionRoute, contains('_httpsUri(sourceUrl, maxLength: 2000)'));
      expect(approvedLegalDeductionRoute, contains('_isValidDate(reviewedOn)'));
      expect(strictDateParser, contains(r"RegExp(r'^\d{4}-\d{2}-\d{2}$')"));
      expect(strictDateParser, contains('parsed.toIso8601String().substring(0, 10) != value'));
      expect(strictDateParser, contains('parsed.year < 1'));
      expect(request, contains("'22008'"));
      expect(httpsUrlValidator, contains(r"RegExp(r'[\x00-\x20\x7f]')"));
      expect(httpsUrlValidator, contains('value.length > maxLength'));
      expect(httpsUrlValidator, contains("uri.scheme.toLowerCase() != 'https'"));
      expect(httpsUrlValidator, contains('uri.host.isEmpty'));
      expect(httpsUrlValidator, contains('uri.userInfo.isNotEmpty'));
    });

    test('tax FX GET only accepts the first date of a valid month', () {
      final getRoute = _between(
        taxFxRatesHandler,
        "if (request.method == 'GET')",
        "if (request.method == 'POST')",
      );
      expect(getRoute, contains("_date(request.uri.queryParameters['tax_month'])"));
      expect(getRoute, contains("!taxMonth.endsWith('-01')"));
      expect(getRoute, contains('Tax month must start on day one'));
    });

    test('imports retain authorization, idempotency and run snapshot guards', () {
      for (var index = 0; index < componentImports.length; index++) {
        final section = componentImports[index];
        expect(section, contains("permission: 'employee.manage'"));
        expect(section, contains('canonicalInput: jsonEncode(['));
        expect(section, contains('operation: operation'));
        expect(section, contains('await _requireSensitive(tx, company)'));
        expect(section, contains("runRows.single[0] != 'attendance_import'"));
        expect(section, contains('entered_by,operation_id'));
        expect(section, contains('CAST(@actor AS uuid),CAST(@operation AS uuid)'));
      }
      for (final auditAction in [
        'payroll.commissions_imported',
        'payroll.bonuses_imported',
        'payroll.incentives_imported',
        'payroll.custom_earnings_imported',
        'payroll.approved_legal_deductions_imported',
        'payroll.custom_deductions_imported',
      ]) {
        expect(payroll, contains(auditAction));
      }
    });

    test('history uses frozen employee numbers and projects entry provenance', () {
      for (final table in [
        'payroll_run_commission',
        'payroll_run_bonus',
        'payroll_run_incentive',
        'payroll_run_custom_earning',
        'payroll_run_approved_legal_deduction',
        'payroll_run_custom_deduction',
      ]) {
        expect(componentHistory, contains('FROM hr.$table'));
      }
      expect(componentHistory, contains('a.employee_no_snapshot'));
      expect(componentHistory, contains('a.company_id='));
      expect(componentHistory, contains('a.run_id='));
      expect(componentHistory, contains('a.employee_id='));
      expect(componentHistory, contains('entered_by::text'));
      expect(componentHistory, contains('created_at::text'));
      expect(componentHistory, contains("'employee_no': row[1]"));
      expect(componentHistory, contains("'entered_by': row["));
      expect(componentHistory, contains("'created_at': row["));
      expect(componentHistory, isNot(contains('e.employee_no')));
    });

    test('component rows remain append-only and tied to imported attendance', () {
      for (final migration in migrations) {
        expect(migration, contains("run_status IS DISTINCT FROM 'attendance_import'"));
        expect(migration, contains('employee must be present'));
        expect(migration, contains('imported payroll snapshot'));
        expect(migration, contains('REVOKE UPDATE, DELETE'));
      }
      expect(commissionMigration, contains('external_reference'));
      expect(bonusMigration, contains('reason text NOT NULL'));
      expect(incentiveMigration, contains('reason text NOT NULL'));
      expect(earningMigration, contains('earning_name text NOT NULL'));
      expect(legalDeductionMigration, contains('legal_source_url'));
      expect(legalDeductionMigration, contains('legal_reviewed_on'));
      expect(customDeductionMigration, contains('approval_reference_ciphertext'));
    });
  });
}
