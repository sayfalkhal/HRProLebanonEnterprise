import 'payroll_calculator.dart' as formulas;

export 'payroll_calculator.dart'
    show
        AbsenceDeductionBasis,
        LeavePayPolicy,
        LeavePayUnitBasis,
        LebanonPayrollTaxBracket,
        LebanonPayrollTaxMethod,
        LebanonPayrollTaxWithholding,
        NssfPayrollEligibility,
        PayrollCurrencyTotals,
        PayrollLine,
        PayrollLineKind,
        PayrollRunSummary,
        calculateAbsenceDeduction,
        calculateApprovedLeaveDeduction,
        calculateEarlyDepartureDeduction,
        calculateLatenessDeduction,
        calculatePayroll,
        compensationAllowanceMinor,
        dailyPayrollEarningsMinor,
        hourlyPayrollEarningsMinor,
        lebanonPayrollTaxWithholding,
        nightShiftAllowanceMinor,
        nssfEmployeeContributionMinor,
        nssfPayrollEligibility,
        overtimeEarningMinor,
        payrollCalendarDayUnitsInclusive,
        payrollSalaryAmountMinor,
        payrollTaxCurrencyToLbpMinor,
        proratedPayrollAmountMinor,
        supportsPayrollPeriod,
        validLebanonPayrollTaxBrackets;

/// Application entry point for payroll formulas already used by payroll runs.
///
/// This facade keeps formula use explicit: policy rates, tax brackets,
/// eligibility, and any exchange rate must come from reviewed input data. It
/// does not supply legal defaults or modify the underlying calculation rules.
final class PayrollFormulaEngine {
  const PayrollFormulaEngine();

  formulas.PayrollRunSummary summarize(List<formulas.PayrollLine> lines) =>
      formulas.calculatePayroll(lines);

  formulas.NssfPayrollEligibility nssfEligibility({
    required bool hasRegistrationNumber,
    required DateTime? registrationDate,
    required DateTime? stoppedDate,
    required DateTime startsOn,
    required DateTime endsOn,
  }) => formulas.nssfPayrollEligibility(
    hasRegistrationNumber: hasRegistrationNumber,
    registrationDate: registrationDate,
    stoppedDate: stoppedDate,
    startsOn: startsOn,
    endsOn: endsOn,
  );

  int? nssfEmployeeContributionMinor({
    required int eligibleWagesMinor,
    required int employeeRateBasisPoints,
    required int? wageBaseCapMinor,
  }) => formulas.nssfEmployeeContributionMinor(
    eligibleWagesMinor: eligibleWagesMinor,
    employeeRateBasisPoints: employeeRateBasisPoints,
    wageBaseCapMinor: wageBaseCapMinor,
  );

  int? currencyToLbpMinor({
    required int amountMinor,
    required int lbpPerCurrencyUnitNumerator,
    required int lbpPerCurrencyUnitDenominator,
  }) => formulas.payrollTaxCurrencyToLbpMinor(
    amountMinor: amountMinor,
    lbpPerCurrencyUnitNumerator: lbpPerCurrencyUnitNumerator,
    lbpPerCurrencyUnitDenominator: lbpPerCurrencyUnitDenominator,
  );

  formulas.LebanonPayrollTaxWithholding? lebanonTaxWithholding({
    required int taxableIncomeToDateMinor,
    required int priorWithheldTaxMinor,
    required int taxDaysToDate,
    required bool primaryEmployer,
    required int annualPersonalDeductionMinor,
    required int annualSpouseDeductionMinor,
    required bool dependentSpouse,
    required int annualChildDeductionMinor,
    required int eligibleDependentChildren,
    required int dailyWorkDaysToDate,
    required int dailyDeductionPerWorkedDayMinor,
    int? pieceworkRateBasisPoints,
    required formulas.LebanonPayrollTaxMethod method,
    required List<formulas.LebanonPayrollTaxBracket> brackets,
  }) => formulas.lebanonPayrollTaxWithholding(
    taxableIncomeToDateMinor: taxableIncomeToDateMinor,
    priorWithheldTaxMinor: priorWithheldTaxMinor,
    taxDaysToDate: taxDaysToDate,
    primaryEmployer: primaryEmployer,
    annualPersonalDeductionMinor: annualPersonalDeductionMinor,
    annualSpouseDeductionMinor: annualSpouseDeductionMinor,
    dependentSpouse: dependentSpouse,
    annualChildDeductionMinor: annualChildDeductionMinor,
    eligibleDependentChildren: eligibleDependentChildren,
    dailyWorkDaysToDate: dailyWorkDaysToDate,
    dailyDeductionPerWorkedDayMinor: dailyDeductionPerWorkedDayMinor,
    pieceworkRateBasisPoints: pieceworkRateBasisPoints,
    method: method,
    brackets: brackets,
  );
}
