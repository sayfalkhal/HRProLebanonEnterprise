import 'dart:io';

import 'package:test/test.dart';

// T064 input snapshots and T074 correction changes are unavailable on this
// base, so this suite asserts only the integration paths present here.

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final engine = File('lib/src/application/payroll_formula_engine.dart')
      .readAsStringSync();
  final calculator = File('lib/src/application/payroll_calculator.dart')
      .readAsStringSync();
  final payrollRuns = File('lib/src/data/payroll_runs.dart').readAsStringSync();

  group('T076 payroll formula and integration source invariants (NOT RUN)', () {
    test('formula facade delegates with explicit, reviewed policy inputs', () {
      expect(engine, contains("import 'payroll_calculator.dart' as formulas;"));
      expect(engine, contains('formulas.calculatePayroll(lines)'));
      expect(engine, contains('formulas.nssfPayrollEligibility('));
      expect(engine, contains('formulas.nssfEmployeeContributionMinor('));
      expect(engine, contains('formulas.payrollTaxCurrencyToLbpMinor('));
      expect(engine, contains('formulas.lebanonPayrollTaxWithholding('));
      expect(engine, contains('required int employeeRateBasisPoints'));
      expect(engine, contains('required List<formulas.LebanonPayrollTaxBracket> brackets'));
      expect(engine, isNot(contains('double')));
      expect(engine, isNot(contains('0.')));

      expect(calculator, contains('BigInt.from(eligibleWagesMinor)'));
      expect(calculator, contains('BigInt.from(employeeRateBasisPoints)'));
      expect(calculator, contains('if (!validLebanonPayrollTaxBrackets(brackets))'));
      expect(calculator, contains('priorWithheldTaxMinor'));
      expect(calculator, contains('creditToDateMinor'));
    });

    test('run calculation is transaction scoped and status gated', () {
      final calculate = _section(
        payrollRuns,
        'Future<Map<String, dynamic>> calculateDraftRun({',
        'Future<Map<String, dynamic>>',
      );
      expect(calculate, contains('operations.apply('));
      expect(calculate, contains("permission: 'employee.manage'"));
      expect(calculate, contains('await _requireSensitive(tx, company)'));
      expect(calculate, contains('FOR UPDATE OF r'));
      expect(calculate, contains("previousStatus == 'attendance_import'"));
      expect(calculate, contains("{'calculation', 'validation'}"));
      expect(calculate, contains('supportsPayrollPeriod('));
      expect(calculate, contains('delete_payroll_employee_calculation'));
    });

    test('period dates are validated and overlapping periods are serialized', () {
      final validation = _section(
        payrollRuns,
        'void validatePayrollPeriodDates({',
        'final class PayrollRuns {',
      );
      final createPeriod = _section(
        payrollRuns,
        'Future<Map<String, dynamic>> createPeriod({',
        'Future<List<Map<String, dynamic>>> runs({',
      );

      expect(validation, contains('DateTime.tryParse(startsOn)'));
      expect(validation, contains('DateTime.tryParse(endsOn)'));
      expect(validation, contains('ends.isBefore(starts)'));
      expect(validation, contains("if (frequency == 'custom') return;"));
      expect(validation, contains('supportsPayrollPeriod('));

      expect(createPeriod, contains('validatePayrollPeriodDates('));
      expect(createPeriod, contains('pg_advisory_xact_lock('));
      expect(createPeriod, contains("'payroll.period:'"));
      expect(createPeriod, contains('starts_on<=CAST(@ends AS date)'));
      expect(createPeriod, contains('ends_on>=CAST(@starts AS date)'));
      expect(createPeriod, contains('if (overlappingPeriods.isNotEmpty)'));
      expect(createPeriod, contains('throw const OperationConflict();'));
      expect(
        createPeriod.indexOf('pg_advisory_xact_lock('),
        lessThan(createPeriod.indexOf('final overlappingPeriods')),
      );
      expect(
        createPeriod.indexOf('if (overlappingPeriods.isNotEmpty)'),
        lessThan(createPeriod.indexOf('INSERT INTO hr.payroll_period')),
      );
    });

    test('tax and NSSF require sourced inputs and preserve ledger linkage', () {
      final tax = _section(
        payrollRuns,
        'Future<({int lines, int issues})> _addIncomeTaxDeduction({',
        'Future<({int lines, int issues})> _addNssfEmployeeDeduction({',
      );
      final nssf = _section(
        payrollRuns,
        'Future<({int lines, int issues})> _addNssfEmployeeDeduction({',
        'Future<({int lines, int issues})> _addScheduledDebtDeductions({',
      );

      expect(tax, contains('_formulaEngine.lebanonTaxWithholding('));
      expect(tax, contains('income_tax_policy_required'));
      expect(tax, contains('income_tax_fx_rate_required'));
      expect(tax, contains('income_tax_calculation_invalid'));
      expect(tax, contains('INSERT INTO hr.payroll_run_income_tax_snapshot'));
      expect(tax, contains('taxable_base'));
      expect(tax, contains('credit'));
      expect(tax, contains('CAST(@fx AS jsonb)'));
      expect(tax, contains('CAST(@declaration AS jsonb)'));
      expect(tax, contains("'income_tax_policy',\n        policyId"));
      expect(tax, contains("_addTotal(totals, entry.key, 'deduction'"));

      expect(nssf, contains('_formulaEngine.nssfEligibility('));
      expect(nssf, contains('NssfPayrollEligibility.splitRequired'));
      expect(nssf, contains('nssf_policy_required'));
      expect(nssf, contains('nssf_policy_source_invalid'));
      expect(nssf, contains('if (employerRate == null)'));
      expect(nssf, contains('nssf_employer_rate_required'));
      expect(nssf, contains('_formulaEngine.nssfEmployeeContributionMinor('));
      expect(nssf, contains("'nssf_policy'"));
      expect(nssf, contains("_addTotal(totals, currency, 'deduction'"));
    });

    test('currency totals stay separated and exact minor-unit guards remain', () {
      final summary = _section(
        calculator,
        'PayrollRunSummary calculatePayroll(List<PayrollLine> lines) {',
        '/// Employer-defined pay treatment for one leave type.',
      );
      expect(summary, contains('final earnings = <String, BigInt>{}'));
      expect(summary, contains('final deductions = <String, BigInt>{}'));
      expect(summary, contains('final currencies = {...earnings.keys, ...deductions.keys}'));
      expect(calculator, contains('totalsByCurrency = Map.unmodifiable(totals)'));

      final taxFormula = _section(
        calculator,
        'LebanonPayrollTaxWithholding? lebanonPayrollTaxWithholding({',
        'bool validLebanonPayrollTaxBrackets(',
      );
      expect(taxFormula, contains('const maxInt = 0x7fffffffffffffff'));
      expect(taxFormula, contains('if (due > BigInt.from(maxInt)'));
      expect(taxFormula, contains('return null;'));
    });

    test('scheduled repayments use due schedule amounts and currency safely', () {
      final repayments = _section(
        payrollRuns,
        'Future<({int lines, int issues})> _addScheduledDebtDeductions({',
        'Future<({int lines, int issues})> _addApprovedLeaveDeductions({',
      );
      expect(repayments, contains("loan_type=@loan_type AND status='approved'"));
      expect(repayments, contains("details['installments']"));
      expect(repayments, contains("item['remaining_minor']"));
      expect(repayments, contains('!dueOn.isBefore(starts)'));
      expect(repayments, contains('!dueOn.isAfter(ends)'));
      expect(repayments, contains("'repayment_currency_mismatch'"));
      expect(repayments, contains('dueMinor > BigInt.from(0x7fffffffffffffff)'));
      expect(repayments, contains('dueMinor.toInt()'));
      expect(repayments, contains('sourceKind'));
      expect(repayments, contains("_addTotal(totals, loanCurrency, 'deduction', dueMinor)"));
    });
  });
}
