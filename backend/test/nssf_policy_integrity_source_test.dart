import 'dart:io';

import 'package:test/test.dart';

String sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final policySchema = File(
    '../db/migrations/074_payroll_nssf_deduction_policy.sql',
  ).readAsStringSync();
  final employerSchema = File(
    '../db/migrations/085_payroll_employer_contributions.sql',
  ).readAsStringSync();
  final payroll = File('lib/src/data/payroll_runs.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/payroll_request.dart')
      .readAsStringSync();
  final calculator = File('lib/src/application/payroll_calculator.dart')
      .readAsStringSync();
  final nssfData = sourceSection(
    payroll,
    'Future<Map<String, dynamic>> configureNssfDeductionPolicy({',
    'Future<List<Map<String, dynamic>>> periods({',
  );
  final nssfRead = sourceSection(
    payroll,
    'Future<List<Map<String, dynamic>>> nssfDeductionPolicies({',
    'Future<Map<String, dynamic>> configureNssfDeductionPolicy({',
  );
  final nssfRequest = sourceSection(
    request,
    'Future<bool> _handleNssfDeductionPolicies(',
    'Future<bool> _handleNightAllowancePolicies(',
  );
  final nssfCalculation = sourceSection(
    payroll,
    'Future<({int lines, int issues})> _addNssfEmployeeDeduction({',
    'Future<({int lines, int issues})> _addScheduledDebtDeductions({',
  );
  final nssfContribution = sourceSection(
    calculator,
    'int? nssfEmployeeContributionMinor({',
    'enum LebanonPayrollTaxMethod',
  );

  group('NSSF policy integrity source coverage (NOT RUN)', () {
    test('policies are unique by company, effective date, and currency', () {
      expect(policySchema, contains('effective_from date NOT NULL'));
      expect(policySchema, contains("currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$')"));
      expect(
        policySchema,
        contains('UNIQUE(company_id,effective_from,currency)'),
      );
      expect(
        policySchema,
        contains('ON hr.company_nssf_deduction_policy(company_id,currency,effective_from DESC,id DESC)'),
      );
      expect(
        nssfRead,
        contains('ORDER BY effective_from DESC,currency,id DESC LIMIT 200'),
      );
    });

    test('application inserts policy versions and PUBLIC cannot update or delete them', () {
      expect(policySchema, contains('PRIMARY KEY(company_id,id)'));
      expect(policySchema, contains('created_by uuid NOT NULL'));
      expect(policySchema, contains('created_at timestamptz NOT NULL DEFAULT now()'));
      expect(
        policySchema,
        contains('REVOKE UPDATE, DELETE ON hr.company_nssf_deduction_policy FROM PUBLIC'),
      );
      expect(policySchema, isNot(contains('UPDATE hr.company_nssf_deduction_policy')));
      expect(policySchema, isNot(contains('DELETE FROM hr.company_nssf_deduction_policy')));
      expect(nssfData, contains('INSERT INTO hr.company_nssf_deduction_policy'));
      expect(nssfData, isNot(contains('UPDATE hr.company_nssf_deduction_policy')));
      expect(nssfData, isNot(contains('DELETE FROM hr.company_nssf_deduction_policy')));
    });

    test('employee and employer rate bounds and optional cap are structural only', () {
      expect(
        policySchema,
        contains('employee_rate_basis_points integer NOT NULL\n    CHECK (employee_rate_basis_points BETWEEN 0 AND 10000)'),
      );
      expect(
        policySchema,
        contains('wage_base_cap_minor bigint CHECK (wage_base_cap_minor > 0)'),
      );
      expect(
        employerSchema,
        contains('employer_rate_basis_points integer\n    CHECK (employer_rate_basis_points BETWEEN 0 AND 10000)'),
      );
      expect(employerSchema, isNot(contains('employer_rate_basis_points integer NOT NULL')));
      expect(nssfData, contains('employeeRateBasisPoints < 0'));
      expect(nssfData, contains('employeeRateBasisPoints > 10000'));
      expect(nssfData, contains('(wageBaseCapMinor != null && wageBaseCapMinor <= 0)'));
      expect(nssfData, contains('employerRateBasisPoints > 10000'));
      expect(nssfData, contains('employer_rate_basis_points'));
    });

    test('source and review fields are required but not independently verified', () {
      expect(policySchema, contains('legal_reference text NOT NULL'));
      expect(policySchema, contains("legal_source_url text NOT NULL CHECK (legal_source_url ~ '^https://')"));
      expect(policySchema, contains('legal_reviewed_on date NOT NULL'));
      expect(nssfData, contains('legalReference.trim().isEmpty'));
      expect(nssfData, contains('legalSourceUrl.trim().isEmpty'));
      expect(nssfData, contains("'legal_reference': legalReference.trim()"));
      expect(nssfData, contains("'legal_source_url': legalSourceUrl.trim()"));
      expect(nssfRequest, contains("legalUri.scheme != 'https'"));
      expect(nssfRequest, contains('legalUri.host.isEmpty'));
      expect(nssfRequest, contains('legalUri.userInfo.isNotEmpty'));
      expect(nssfRequest, isNot(contains('HttpClient')));
      expect(nssfData, isNot(contains('HttpClient')));
    });

    test('period policy changes fail closed and selection is effective at start', () {
      expect(
        nssfCalculation,
        contains('effective_from>CAST(@starts AS date)'),
      );
      expect(
        nssfCalculation,
        contains('effective_from<=CAST(@ends AS date)'),
      );
      expect(nssfCalculation, contains("'nssf_policy_change_during_period'"));
      expect(
        nssfCalculation,
        contains('effective_from<=CAST(@starts AS date)'),
      );
      expect(
        nssfCalculation,
        contains('ORDER BY effective_from DESC,id DESC LIMIT 1'),
      );
      expect(nssfCalculation, contains("'nssf_policy_required'"));
      expect(nssfCalculation, contains("'nssf_policy_review_after_period_start'"));
    });

    test('eligible wage cap applies to the aggregate and result lines retain policy ID', () {
      expect(
        nssfCalculation,
        contains('.fold<BigInt>(BigInt.zero, (sum, wage) => sum + wage.value)'),
      );
      expect(
        nssfCalculation,
        contains('wageBaseCapMinor: cap'),
      );
      expect(
        nssfContribution,
        contains('wageBaseCapMinor == null || eligibleWagesMinor <= wageBaseCapMinor'),
      );
      expect(nssfContribution, contains('? eligibleWagesMinor'));
      expect(nssfContribution, contains(': wageBaseCapMinor'));
      expect(nssfCalculation, contains("'nssf_policy'"));
      expect(nssfCalculation, contains('policy[0] as String'));
      expect(nssfCalculation, contains("'nssf_employee_contribution'"));
      expect(nssfCalculation, contains("'employer_nssf_contribution'"));
    });
  });
}
