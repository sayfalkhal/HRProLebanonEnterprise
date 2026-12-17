import 'overtime_policy.dart';
import 'payroll_formula_engine.dart';

/// Exact-money primitives for payroll calculations.
///
/// Amounts stay in integer minor units and totals stay separated by currency.
/// This engine deliberately does not convert currencies or decide how leave,
/// overtime, tax, or social-security rules should be paid or deducted.
enum PayrollLineKind { earning, deduction }

enum LeavePayUnitBasis { calendarDay, scheduledWorkDay }

enum AbsenceDeductionBasis { scheduledWorkday, calendarDay }

enum NssfPayrollEligibility { eligible, notRegistered, splitRequired, invalid }

NssfPayrollEligibility nssfPayrollEligibility({
  required bool hasRegistrationNumber,
  required DateTime? registrationDate,
  required DateTime? stoppedDate,
  required DateTime startsOn,
  required DateTime endsOn,
}) {
  if (endsOn.isBefore(startsOn) ||
      (stoppedDate != null &&
          (registrationDate == null ||
              stoppedDate.isBefore(registrationDate)))) {
    return NssfPayrollEligibility.invalid;
  }
  if (!hasRegistrationNumber) return NssfPayrollEligibility.notRegistered;
  if (registrationDate == null) return NssfPayrollEligibility.invalid;
  if (registrationDate.isAfter(endsOn) ||
      (stoppedDate != null && stoppedDate.isBefore(startsOn))) {
    return NssfPayrollEligibility.notRegistered;
  }
  if (registrationDate.isAfter(startsOn) ||
      (stoppedDate != null && !stoppedDate.isAfter(endsOn))) {
    return NssfPayrollEligibility.splitRequired;
  }
  return NssfPayrollEligibility.eligible;
}

/// Calculates an employee NSSF deduction from an explicitly reviewed policy.
/// Rates are basis points; currency conversion and wage eligibility are policy
/// inputs, never inferred by this function.
int? nssfEmployeeContributionMinor({
  required int eligibleWagesMinor,
  required int employeeRateBasisPoints,
  required int? wageBaseCapMinor,
}) {
  if (eligibleWagesMinor < 0 ||
      employeeRateBasisPoints < 0 ||
      employeeRateBasisPoints > 10000 ||
      (wageBaseCapMinor != null && wageBaseCapMinor <= 0)) {
    return null;
  }
  final cappedWages =
      wageBaseCapMinor == null || eligibleWagesMinor <= wageBaseCapMinor
      ? eligibleWagesMinor
      : wageBaseCapMinor;
  final numerator =
      BigInt.from(cappedWages) * BigInt.from(employeeRateBasisPoints);
  final amount = (numerator + BigInt.from(5000)) ~/ BigInt.from(10000);
  if (amount > BigInt.from(0x7fffffffffffffff)) return null;
  return amount.toInt();
}

enum LebanonPayrollTaxMethod { progressive, dailyPaidHourly, piecework }

class LebanonPayrollTaxBracket {
  const LebanonPayrollTaxBracket({
    required this.annualUpperBoundMinor,
    required this.rateBasisPoints,
  });

  /// Null is allowed only on the final, unbounded band.
  final int? annualUpperBoundMinor;
  final int rateBasisPoints;
}

class LebanonPayrollTaxWithholding {
  const LebanonPayrollTaxWithholding({
    required this.taxDueToDateMinor,
    required this.withholdingMinor,
    required this.creditToDateMinor,
    required this.taxableBaseToDateMinor,
  });

  final int taxDueToDateMinor;
  final int withholdingMinor;
  final int creditToDateMinor;
  final int taxableBaseToDateMinor;
}

/// Converts one currency's minor units to LBP minor units using a sourced
/// LBP-per-major-unit rational rate (for example, 89,500/1 LBP per USD).
int? payrollTaxCurrencyToLbpMinor({
  required int amountMinor,
  required int lbpPerCurrencyUnitNumerator,
  required int lbpPerCurrencyUnitDenominator,
}) {
  if (amountMinor < 0 ||
      lbpPerCurrencyUnitNumerator <= 0 ||
      lbpPerCurrencyUnitDenominator <= 0) {
    return null;
  }
  final numerator =
      BigInt.from(amountMinor) * BigInt.from(lbpPerCurrencyUnitNumerator);
  final denominator = BigInt.from(lbpPerCurrencyUnitDenominator);
  final converted = (numerator + denominator ~/ BigInt.from(2)) ~/ denominator;
  if (converted > BigInt.from(0x7fffffffffffffff)) return null;
  return converted.toInt();
}

/// Assesses cumulative Lebanese payroll tax in LBP minor units.
///
/// The caller must supply the official, effective tax schedule and converted
/// LBP taxable earnings. Foreign-currency conversion, source-code eligibility,
/// legal exemptions and employee declarations are resolved and snapshotted by
/// the policy/data layer, not inferred here. Annual bands and allowances are
/// prorated to the employment-to-date span using the statutory 30-day month
/// convention (360 days per year).
LebanonPayrollTaxWithholding? lebanonPayrollTaxWithholding({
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
  required LebanonPayrollTaxMethod method,
  required List<LebanonPayrollTaxBracket> brackets,
}) {
  if (taxableIncomeToDateMinor < 0 ||
      priorWithheldTaxMinor < 0 ||
      taxDaysToDate < 1 ||
      taxDaysToDate > 360 ||
      annualPersonalDeductionMinor < 0 ||
      annualSpouseDeductionMinor < 0 ||
      annualChildDeductionMinor < 0 ||
      eligibleDependentChildren < 0 ||
      eligibleDependentChildren > 5 ||
      dailyWorkDaysToDate < 0 ||
      dailyWorkDaysToDate > 360 ||
      (method == LebanonPayrollTaxMethod.dailyPaidHourly &&
          dailyWorkDaysToDate > taxDaysToDate) ||
      dailyDeductionPerWorkedDayMinor < 0 ||
      (pieceworkRateBasisPoints != null &&
          (pieceworkRateBasisPoints < 0 || pieceworkRateBasisPoints > 10000)) ||
      (method == LebanonPayrollTaxMethod.piecework &&
          pieceworkRateBasisPoints == null) ||
      !validLebanonPayrollTaxBrackets(brackets)) {
    return null;
  }

  var deduction = BigInt.zero;
  switch (method) {
    case LebanonPayrollTaxMethod.progressive:
      if (primaryEmployer) {
        deduction = BigInt.from(annualPersonalDeductionMinor);
        if (dependentSpouse) {
          deduction += BigInt.from(annualSpouseDeductionMinor);
        }
        deduction +=
            BigInt.from(annualChildDeductionMinor) *
            BigInt.from(eligibleDependentChildren);
      }
      break;
    case LebanonPayrollTaxMethod.dailyPaidHourly:
      deduction =
          BigInt.from(dailyDeductionPerWorkedDayMinor) *
          BigInt.from(dailyWorkDaysToDate);
      break;
    case LebanonPayrollTaxMethod.piecework:
      // The effective-dated, source-reviewed rate is supplied by the policy.
      final dueNumerator =
          BigInt.from(taxableIncomeToDateMinor) *
          BigInt.from(pieceworkRateBasisPoints!);
      final due = (dueNumerator + BigInt.from(5000)) ~/ BigInt.from(10000);
      final previous = BigInt.from(priorWithheldTaxMinor);
      final withheld = due > previous ? due - previous : BigInt.zero;
      final credit = previous > due ? previous - due : BigInt.zero;
      if (due > BigInt.from(0x7fffffffffffffff) ||
          withheld > BigInt.from(0x7fffffffffffffff) ||
          credit > BigInt.from(0x7fffffffffffffff)) {
        return null;
      }
      return LebanonPayrollTaxWithholding(
        taxDueToDateMinor: due.toInt(),
        withholdingMinor: withheld.toInt(),
        creditToDateMinor: credit.toInt(),
        taxableBaseToDateMinor: taxableIncomeToDateMinor,
      );
  }

  final scaleDays = BigInt.from(taxDaysToDate);
  final taxableIncome = BigInt.from(taxableIncomeToDateMinor);
  final proratedDeduction = method == LebanonPayrollTaxMethod.dailyPaidHourly
      ? deduction
      : (deduction * scaleDays + BigInt.from(180)) ~/ BigInt.from(360);
  final taxableBase = taxableIncome > proratedDeduction
      ? taxableIncome - proratedDeduction
      : BigInt.zero;
  var lowerBound = BigInt.zero;
  var taxNumerator = BigInt.zero;
  for (final bracket in brackets) {
    final annualUpper = bracket.annualUpperBoundMinor;
    final upperBound = annualUpper == null
        ? taxableBase
        : (BigInt.from(annualUpper) * scaleDays + BigInt.from(180)) ~/
              BigInt.from(360);
    final cappedUpper = upperBound < taxableBase ? upperBound : taxableBase;
    if (cappedUpper > lowerBound) {
      taxNumerator +=
          (cappedUpper - lowerBound) * BigInt.from(bracket.rateBasisPoints);
    }
    lowerBound = upperBound;
    if (lowerBound >= taxableBase) break;
  }
  final due = (taxNumerator + BigInt.from(5000)) ~/ BigInt.from(10000);
  final previous = BigInt.from(priorWithheldTaxMinor);
  final withheld = due > previous ? due - previous : BigInt.zero;
  final credit = previous > due ? previous - due : BigInt.zero;
  const maxInt = 0x7fffffffffffffff;
  if (due > BigInt.from(maxInt) ||
      withheld > BigInt.from(maxInt) ||
      credit > BigInt.from(maxInt) ||
      taxableBase > BigInt.from(maxInt)) {
    return null;
  }
  return LebanonPayrollTaxWithholding(
    taxDueToDateMinor: due.toInt(),
    withholdingMinor: withheld.toInt(),
    creditToDateMinor: credit.toInt(),
    taxableBaseToDateMinor: taxableBase.toInt(),
  );
}

bool validLebanonPayrollTaxBrackets(List<LebanonPayrollTaxBracket> brackets) {
  if (brackets.isEmpty || brackets.last.annualUpperBoundMinor != null) {
    return false;
  }
  var previous = 0;
  for (var i = 0; i < brackets.length; i++) {
    final bracket = brackets[i];
    final upper = bracket.annualUpperBoundMinor;
    if (bracket.rateBasisPoints < 0 ||
        bracket.rateBasisPoints > 10000 ||
        (upper != null && (upper <= previous || upper <= 0)) ||
        (upper == null && i != brackets.length - 1)) {
      return false;
    }
    if (upper != null) previous = upper;
  }
  return true;
}

/// Calculates an hourly night allowance using integer minor units and
/// half-up rounding. No currency conversion or premium rate is inferred.
int? nightShiftAllowanceMinor({
  required int rateMinorPerHour,
  required int minutes,
}) {
  if (rateMinorPerHour < 0 || minutes < 0) return null;
  final numerator = BigInt.from(rateMinorPerHour) * BigInt.from(minutes);
  final amount = (numerator + BigInt.from(30)) ~/ BigInt.from(60);
  if (amount > BigInt.from(0x7fffffffffffffff)) return null;
  return amount.toInt();
}

/// Calculates an allowance from the employer-entered unit on an effective
/// compensation record. Monthly amounts follow payroll periods; attendance
/// amounts use verified day/minute summaries.
int? compensationAllowanceMinor({
  required int rateMinor,
  required String basis,
  required String periodFrequency,
  required DateTime startsOn,
  required DateTime endsOn,
  required Map<String, dynamic>? attendanceTotals,
}) {
  if (rateMinor < 0) return null;
  if (rateMinor == 0) return 0;
  if (basis == 'monthly') {
    return payrollSalaryAmountMinor(
      salaryMinor: rateMinor,
      periodFrequency: periodFrequency,
      salaryFrequency: 'monthly',
      startsOn: startsOn,
      endsOn: endsOn,
    );
  }
  if (attendanceTotals == null) return null;
  if (basis == 'per_workday') {
    final full = attendanceTotals['daily_full_work_days'];
    final partial = attendanceTotals['daily_partial_work_days'];
    if (full is! int || partial is! int || full < 0 || partial < 0) {
      return null;
    }
    final amount =
        BigInt.from(rateMinor) * (BigInt.from(full) + BigInt.from(partial));
    if (amount > BigInt.from(0x7fffffffffffffff)) return null;
    return amount.toInt();
  }
  if (basis == 'per_worked_hour') {
    final minutes = attendanceTotals['worked_minutes'];
    if (minutes is! int || minutes < 0) return null;
    final numerator = BigInt.from(rateMinor) * BigInt.from(minutes);
    final amount = (numerator + BigInt.from(30)) ~/ BigInt.from(60);
    if (amount > BigInt.from(0x7fffffffffffffff)) return null;
    return amount.toInt();
  }
  return null;
}

/// True when a period matches a payroll cycle the calculator supports.
/// A 28-to-27 period is a complete monthly cycle with a fixed 28th start;
/// it deliberately does not prorate the contract's monthly salary.
bool supportsPayrollPeriod({
  required String frequency,
  required DateTime startsOn,
  required DateTime endsOn,
}) {
  if (endsOn.isBefore(startsOn)) return false;
  final days = endsOn.difference(startsOn).inDays + 1;
  if (frequency == 'monthly') {
    final nextMonth = DateTime(startsOn.year, startsOn.month + 1, 1);
    return startsOn.day == 1 &&
        endsOn == nextMonth.subtract(const Duration(days: 1));
  }
  if (frequency == 'weekly') return days == 7;
  if (frequency == 'biweekly') return days == 14;
  if (frequency == 'semimonthly') {
    final nextMonthStart = DateTime(startsOn.year, startsOn.month + 1, 1);
    final lastDay = nextMonthStart.subtract(const Duration(days: 1)).day;
    return (startsOn.day == 1 &&
            endsOn.day == 15 &&
            startsOn.month == endsOn.month &&
            startsOn.year == endsOn.year) ||
        (startsOn.day == 16 &&
            endsOn.day == lastDay &&
            startsOn.month == endsOn.month &&
            startsOn.year == endsOn.year);
  }
  if (frequency == '28_to_27') {
    return startsOn.day == 28 &&
        endsOn == DateTime(startsOn.year, startsOn.month + 1, 27);
  }
  return false;
}

/// Returns the multiplier for a contract's salary unit in one supported
/// payroll period. Unsupported combinations stay blocked for validation.
int? payrollSalaryAmountMinor({
  required int salaryMinor,
  required String periodFrequency,
  required String salaryFrequency,
  required DateTime startsOn,
  required DateTime endsOn,
}) {
  if (!supportsPayrollPeriod(
    frequency: periodFrequency,
    startsOn: startsOn,
    endsOn: endsOn,
  )) {
    return null;
  }
  if (salaryMinor <= 0) return null;
  switch ((periodFrequency, salaryFrequency)) {
    case ('monthly', 'monthly'):
    case ('28_to_27', 'monthly'):
      return salaryMinor;
    case ('semimonthly', 'monthly'):
      if (salaryMinor < 2) return null;
      final firstHalf = salaryMinor ~/ 2;
      return startsOn.day == 1 ? firstHalf : salaryMinor - firstHalf;
    case ('weekly', 'weekly'):
      return salaryMinor;
    case ('biweekly', 'weekly'):
      final amount = BigInt.from(salaryMinor) * BigInt.two;
      if (amount > BigInt.from(0x7fffffffffffffff)) return null;
      return amount.toInt();
    default:
      return null;
  }
}

/// Prorates a monthly-salary period amount using the employer-selected unit
/// basis. The base amount still comes from [payrollSalaryAmountMinor], so a
/// full monthly or semimonthly period keeps its existing salary multiplier.
int? payrollCalendarDayUnitsInclusive({
  required DateTime from,
  required DateTime to,
}) {
  final firstDay = DateTime.utc(from.year, from.month, from.day);
  final lastDay = DateTime.utc(to.year, to.month, to.day);
  if (lastDay.isBefore(firstDay)) return null;
  return lastDay.difference(firstDay).inDays + 1;
}

/// Prorates a monthly-salary period amount using the employer-selected unit
/// basis. The base amount still comes from [payrollSalaryAmountMinor], so a
/// full monthly or semimonthly period keeps its existing salary multiplier.
int? proratedPayrollAmountMinor({
  required int periodAmountMinor,
  required int eligibleUnits,
  required int periodUnits,
}) {
  if (periodAmountMinor < 0 ||
      eligibleUnits < 0 ||
      periodUnits <= 0 ||
      eligibleUnits > periodUnits) {
    return null;
  }
  final numerator = BigInt.from(periodAmountMinor) * BigInt.from(eligibleUnits);
  final denominator = BigInt.from(periodUnits);
  final rounded = (numerator + denominator ~/ BigInt.two) ~/ denominator;
  if (rounded > BigInt.from(0x7fffffffffffffff)) return null;
  return rounded.toInt();
}

/// Calculates hourly base earnings from a closed attendance summary.
///
/// Payroll must not silently absorb unresolved overtime or attendance data
/// errors into the ordinary hourly rate. Such periods remain in validation
/// until the source is corrected or an explicit overtime policy is added.
int? hourlyPayrollEarningsMinor({
  required int rateMinor,
  required Map<String, dynamic>? attendanceTotals,
  required String periodFrequency,
  required DateTime startsOn,
  required DateTime endsOn,
}) {
  if (rateMinor <= 0 ||
      attendanceTotals == null ||
      !supportsPayrollPeriod(
        frequency: periodFrequency,
        startsOn: startsOn,
        endsOn: endsOn,
      )) {
    return null;
  }
  final workedMinutes = attendanceTotals['worked_minutes'];
  if (workedMinutes is! int || workedMinutes < 0) return null;
  for (final key in [
    'overtime_candidate_minutes',
    'missing_punches',
    'duplicate_count',
    'invalid_count',
    'day_off_work_minutes',
    'company_holiday_work_minutes',
    'public_reference_holiday_work_minutes',
  ]) {
    final value = attendanceTotals[key];
    if (value is! int || value < 0 || value > 0) return null;
  }
  final nightWorkMinutes = attendanceTotals['night_work_minutes'];
  if (nightWorkMinutes != null &&
      (nightWorkMinutes is! int || nightWorkMinutes != 0)) {
    return null;
  }
  if (workedMinutes == 0) return 0;
  final numerator = BigInt.from(rateMinor) * BigInt.from(workedMinutes);
  // Half-up rounding to the currency's minor unit, with no binary floats.
  final amount = (numerator * BigInt.two + BigInt.from(60)) ~/ BigInt.from(120);
  if (amount > BigInt.from(0x7fffffffffffffff)) return null;
  return amount.toInt();
}

/// Calculates daily base earnings for complete scheduled days only.
///
/// A partial scheduled day, attendance data error, or overtime candidate blocks
/// this calculation until the employer's corresponding pay rule is explicit.
int? dailyPayrollEarningsMinor({
  required int rateMinor,
  required Map<String, dynamic>? attendanceTotals,
  required String periodFrequency,
  required DateTime startsOn,
  required DateTime endsOn,
}) {
  if (rateMinor <= 0 ||
      attendanceTotals == null ||
      !supportsPayrollPeriod(
        frequency: periodFrequency,
        startsOn: startsOn,
        endsOn: endsOn,
      )) {
    return null;
  }
  final fullDays = attendanceTotals['daily_full_work_days'];
  final partialDays = attendanceTotals['daily_partial_work_days'];
  if (fullDays is! int ||
      fullDays < 0 ||
      partialDays is! int ||
      partialDays < 0 ||
      partialDays > 0) {
    return null;
  }
  for (final key in [
    'overtime_candidate_minutes',
    'missing_punches',
    'duplicate_count',
    'invalid_count',
    'day_off_work_minutes',
    'company_holiday_work_minutes',
    'public_reference_holiday_work_minutes',
  ]) {
    final value = attendanceTotals[key];
    if (value is! int || value < 0 || value > 0) return null;
  }
  final nightWorkMinutes = attendanceTotals['night_work_minutes'];
  if (nightWorkMinutes != null &&
      (nightWorkMinutes is! int || nightWorkMinutes != 0)) {
    return null;
  }
  final amount = BigInt.from(rateMinor) * BigInt.from(fullDays);
  if (amount > BigInt.from(0x7fffffffffffffff)) return null;
  return amount.toInt();
}

/// Calculates the additional earning attached to one approved attendance
/// overtime request. Monthly/daily pay uses the configured full multiplier;
/// hourly base pay already includes the ordinary rate for every worked minute,
/// so hourly pay adds only the configured premium above 1.0.
int? overtimeEarningMinor({
  required int rateMinor,
  required int minutes,
  required int factorBasisPoints,
  required String category,
  required String payBasis,
  required int? requiredWorkMinutes,
}) {
  if (rateMinor <= 0 ||
      minutes <= 0 ||
      factorBasisPoints <= 0 ||
      !{'workday', 'weekly_rest', 'company_holiday'}.contains(category) ||
      !{'monthly', 'daily', 'hourly'}.contains(payBasis)) {
    return null;
  }
  if (payBasis == 'daily' &&
      !{'workday', 'company_holiday'}.contains(category)) {
    return null;
  }
  if (payBasis != 'hourly' &&
      (requiredWorkMinutes == null || requiredWorkMinutes <= 0)) {
    return null;
  }
  final payableFactor = payBasis == 'hourly'
      ? factorBasisPoints - overtimeFactorScale
      : factorBasisPoints;
  if (payableFactor < 0) return null;
  if (payableFactor == 0) return 0;
  final denominator = payBasis == 'hourly'
      ? 60 * overtimeFactorScale
      : requiredWorkMinutes! * overtimeFactorScale;
  final numerator =
      BigInt.from(rateMinor) *
      BigInt.from(minutes) *
      BigInt.from(payableFactor);
  final rounded =
      (numerator * BigInt.two + BigInt.from(denominator)) ~/
      BigInt.from(denominator * 2);
  if (rounded > BigInt.from(0x7fffffffffffffff)) return null;
  return rounded.toInt();
}

final class PayrollLine {
  PayrollLine({
    required this.code,
    required this.kind,
    required this.currency,
    required this.amountMinor,
    this.sourceKind,
    this.sourceId,
  }) {
    if (code.isEmpty || code.length > 80) {
      throw ArgumentError.value(code, 'code', 'Must be 1 to 80 characters');
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw ArgumentError.value(currency, 'currency', 'Use a 3-letter code');
    }
    if (amountMinor <= 0) {
      throw ArgumentError.value(amountMinor, 'amountMinor', 'Must be positive');
    }
    if ((sourceKind == null) != (sourceId == null)) {
      throw ArgumentError('sourceKind and sourceId must be supplied together');
    }
  }

  final String code;
  final PayrollLineKind kind;
  final String currency;
  final int amountMinor;
  final String? sourceKind;
  final String? sourceId;

  /// Parses a decimal string without passing through binary floating point.
  /// The payroll ledger stores amounts to two decimal places.
  static int parseMinorUnits(String amount) {
    if (!RegExp(r'^\d{1,15}(?:\.\d{1,2})?$').hasMatch(amount)) {
      throw ArgumentError.value(amount, 'amount', 'Invalid decimal amount');
    }
    final parts = amount.split('.');
    final whole = int.parse(parts.first);
    final fraction = parts.length == 1
        ? 0
        : int.parse(parts.last.padRight(2, '0'));
    return whole * 100 + fraction;
  }
}

/// Evaluates one reviewed formula snapshot and converts its exact result into
/// a payroll line. The caller supplies the expected formula identity/version
/// and line metadata from the contract that selected this snapshot.
///
/// This is an in-memory evaluation boundary; it does not persist formula
/// versions or historical payroll results. Evaluation errors are propagated,
/// and no rounding, currency conversion, or fallback amount is applied.
PayrollLine evaluatePayrollFormulaLine({
  required PayrollFormulaSnapshot snapshot,
  required String expectedFormulaId,
  required int expectedVersion,
  required String code,
  required PayrollLineKind kind,
  required String currency,
  required Map<String, BigInt> variables,
  String? sourceKind,
  String? sourceId,
}) {
  if (snapshot.formulaId != expectedFormulaId || expectedFormulaId.isEmpty) {
    throw ArgumentError.value(
      snapshot.formulaId,
      'snapshot.formulaId',
      'Does not match the contract formula id',
    );
  }
  if (expectedVersion <= 0 || snapshot.version != expectedVersion) {
    throw ArgumentError.value(
      snapshot.version,
      'snapshot.version',
      'Does not match the contract formula version',
    );
  }
  if (code.isEmpty || code.length > 80) {
    throw ArgumentError.value(code, 'code', 'Must be 1 to 80 characters');
  }
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
    throw ArgumentError.value(currency, 'currency', 'Use a 3-letter code');
  }

  final compiled = snapshot.compile();
  if (compiled.formulaId != expectedFormulaId ||
      compiled.version != expectedVersion ||
      compiled.formulaId != snapshot.formulaId ||
      compiled.version != snapshot.version ||
      compiled.expression != snapshot.expression ||
      !compiled.allowlist.containsAll(snapshot.allowlist) ||
      !snapshot.allowlist.containsAll(compiled.allowlist)) {
    throw StateError('Compiled formula does not match its snapshot');
  }
  final expectedVariables = compiled.variables;
  if (variables.length != expectedVariables.length ||
      !variables.keys.toSet().containsAll(expectedVariables) ||
      !expectedVariables.containsAll(variables.keys)) {
    throw ArgumentError.value(
      variables.keys.toSet(),
      'variables',
      'Must exactly match the formula variables',
    );
  }
  final minInt64 = BigInt.parse('-9223372036854775808');
  final maxInt64 = BigInt.parse('9223372036854775807');
  for (final entry in variables.entries) {
    if (entry.value < minInt64 || entry.value > maxInt64) {
      throw RangeError('Formula variable ${entry.key} exceeds signed int64');
    }
  }

  final amount = compiled.evaluate(variables);
  if (amount <= BigInt.zero || amount > maxInt64) {
    throw RangeError('Formula result must be a positive signed int64 amount');
  }
  return PayrollLine(
    code: code,
    kind: kind,
    currency: currency,
    amountMinor: amount.toInt(),
    sourceKind: sourceKind,
    sourceId: sourceId,
  );
}

final class PayrollCurrencyTotals {
  const PayrollCurrencyTotals({
    required this.earningsMinor,
    required this.deductionsMinor,
  });

  final int earningsMinor;
  final int deductionsMinor;
  int get netMinor => earningsMinor - deductionsMinor;
}

final class PayrollRunSummary {
  PayrollRunSummary(Map<String, PayrollCurrencyTotals> totals)
    : totalsByCurrency = Map.unmodifiable(totals);

  final Map<String, PayrollCurrencyTotals> totalsByCurrency;
}

/// Sums earning and deduction lines independently for each currency.
///
/// For example, a leave deduction can be added only after an explicit company
/// policy has determined its amount and currency. The calculator will not
/// silently combine USD and LBP or invent an exchange rate.
PayrollRunSummary calculatePayroll(List<PayrollLine> lines) {
  final earnings = <String, BigInt>{};
  final deductions = <String, BigInt>{};
  for (final line in lines) {
    final totals = line.kind == PayrollLineKind.earning ? earnings : deductions;
    totals.update(
      line.currency,
      (current) => current + BigInt.from(line.amountMinor),
      ifAbsent: () => BigInt.from(line.amountMinor),
    );
  }
  final currencies = {...earnings.keys, ...deductions.keys}.toList()..sort();
  const maxInt = 0x7fffffffffffffff;
  final maxBigInt = BigInt.from(maxInt);
  return PayrollRunSummary({
    for (final currency in currencies)
      currency: _checkedCurrencyTotals(
        earnings[currency] ?? BigInt.zero,
        deductions[currency] ?? BigInt.zero,
        maxBigInt,
      ),
  });
}

PayrollCurrencyTotals _checkedCurrencyTotals(
  BigInt earnings,
  BigInt deductions,
  BigInt maxInt,
) {
  if (earnings > maxInt || deductions > maxInt) {
    throw RangeError('Payroll currency total exceeds the supported amount');
  }
  final net = earnings - deductions;
  if (net < -maxInt - BigInt.one || net > maxInt) {
    throw RangeError('Payroll currency net exceeds the supported amount');
  }
  return PayrollCurrencyTotals(
    earningsMinor: earnings.toInt(),
    deductionsMinor: deductions.toInt(),
  );
}

/// Employer-defined pay treatment for one leave type. There are intentionally
/// no built-in values: a company must supply its own reviewed policy.
final class LeavePayPolicy {
  const LeavePayPolicy({
    required this.leaveType,
    required this.paidBasisPoints,
    required this.unitBasis,
    required this.unitsPerPayrollPeriod,
  });

  final String leaveType;

  /// 0 means fully unpaid, 10,000 means fully paid, and values in between are
  /// an explicitly configured partial-pay rate.
  final int paidBasisPoints;
  final LeavePayUnitBasis unitBasis;
  final int unitsPerPayrollPeriod;

  void validate() {
    if (leaveType.isEmpty ||
        paidBasisPoints < 0 ||
        paidBasisPoints > 10000 ||
        unitsPerPayrollPeriod <= 0) {
      throw ArgumentError('Invalid leave payroll policy');
    }
  }
}

/// Produces an exact unpaid-leave deduction from explicit policy inputs.
///
/// [unitsInPayrollPeriod] must already be calculated from the company's chosen
/// calendar-day or scheduled-workday basis. Pending/rejected leave is ignored.
/// Rounding is half-up to the smallest stored money unit. Fully paid leave, or
/// a deduction that rounds to zero, produces no deduction line.
PayrollLine? calculateApprovedLeaveDeduction({
  required String leaveId,
  required String leaveType,
  required String status,
  required int unitsInPayrollPeriod,
  required int baseSalaryMinor,
  required String currency,
  required LeavePayPolicy policy,
}) {
  policy.validate();
  if (status != 'approved') return null;
  if (leaveType != policy.leaveType) {
    throw ArgumentError('Leave type does not match its payroll policy');
  }
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
    throw ArgumentError.value(currency, 'currency', 'Use a 3-letter code');
  }
  if (leaveId.isEmpty ||
      unitsInPayrollPeriod <= 0 ||
      unitsInPayrollPeriod > policy.unitsPerPayrollPeriod ||
      baseSalaryMinor <= 0) {
    throw ArgumentError('Invalid approved leave payroll input');
  }
  final unpaidBasisPoints = 10000 - policy.paidBasisPoints;
  if (unpaidBasisPoints == 0) return null;
  final numerator =
      BigInt.from(baseSalaryMinor) *
      BigInt.from(unpaidBasisPoints) *
      BigInt.from(unitsInPayrollPeriod);
  final denominator =
      BigInt.from(10000) * BigInt.from(policy.unitsPerPayrollPeriod);
  final roundedMinor =
      (numerator * BigInt.two + denominator) ~/ (denominator * BigInt.two);
  if (roundedMinor == BigInt.zero) return null;
  if (roundedMinor > BigInt.from(0x7fffffffffffffff)) {
    throw RangeError('Approved leave deduction exceeds the supported amount');
  }
  return PayrollLine(
    code: 'unpaid_leave_$leaveType',
    kind: PayrollLineKind.deduction,
    currency: currency,
    amountMinor: roundedMinor.toInt(),
    sourceKind: 'leave',
    sourceId: leaveId,
  );
}

/// Produces an exact earning for approved paid leave from explicit policy
/// inputs. The caller must use a period base amount in the matching currency
/// and ensure these leave units are not already included in attended paid
/// units. Pending/rejected leave is ignored. Rounding is half-up in minor
/// units; fully unpaid leave, or an earning that rounds to zero, produces no
/// line.
PayrollLine? calculateApprovedLeaveEarning({
  required String leaveId,
  required String leaveType,
  required String status,
  required int unitsInPayrollPeriod,
  required int baseSalaryMinor,
  required String currency,
  required LeavePayPolicy policy,
}) {
  policy.validate();
  if (status != 'approved') return null;
  if (leaveType != policy.leaveType) {
    throw ArgumentError('Leave type does not match its payroll policy');
  }
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
    throw ArgumentError.value(currency, 'currency', 'Use a 3-letter code');
  }
  if (leaveId.isEmpty ||
      unitsInPayrollPeriod <= 0 ||
      unitsInPayrollPeriod > policy.unitsPerPayrollPeriod ||
      baseSalaryMinor <= 0) {
    throw ArgumentError('Invalid approved leave payroll input');
  }
  if (policy.paidBasisPoints == 0) return null;
  final numerator =
      BigInt.from(baseSalaryMinor) *
      BigInt.from(policy.paidBasisPoints) *
      BigInt.from(unitsInPayrollPeriod);
  final denominator =
      BigInt.from(10000) * BigInt.from(policy.unitsPerPayrollPeriod);
  final roundedMinor =
      (numerator * BigInt.two + denominator) ~/ (denominator * BigInt.two);
  if (roundedMinor == BigInt.zero) return null;
  if (roundedMinor > BigInt.from(0x7fffffffffffffff)) {
    throw RangeError('Approved leave earning exceeds the supported amount');
  }
  return PayrollLine(
    code: 'paid_leave_$leaveType',
    kind: PayrollLineKind.earning,
    currency: currency,
    amountMinor: roundedMinor.toInt(),
    sourceKind: 'leave',
    sourceId: leaveId,
  );
}

/// Calculates an employer-configured deduction for unjustified absences.
/// The denominator is selected by the active company policy and the salary
/// amount is the prorated monthly contract salary for this payroll period.
/// Rounding is half-up in minor units; no statutory rate is inferred.
PayrollLine? calculateAbsenceDeduction({
  required int absenceDays,
  required int unitsInPayrollPeriod,
  required int baseSalaryMinor,
  required String currency,
  required String attendancePeriodId,
}) {
  if (absenceDays <= 0) return null;
  if (unitsInPayrollPeriod <= 0 ||
      absenceDays > unitsInPayrollPeriod ||
      baseSalaryMinor <= 0 ||
      attendancePeriodId.isEmpty ||
      !RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
    return null;
  }
  final numerator = BigInt.from(baseSalaryMinor) * BigInt.from(absenceDays);
  final denominator = BigInt.from(unitsInPayrollPeriod);
  final roundedMinor =
      (numerator * BigInt.two + denominator) ~/ (denominator * BigInt.two);
  if (roundedMinor <= BigInt.zero ||
      roundedMinor > BigInt.from(0x7fffffffffffffff)) {
    return null;
  }
  return PayrollLine(
    code: 'absence_deduction',
    kind: PayrollLineKind.deduction,
    currency: currency,
    amountMinor: roundedMinor.toInt(),
    sourceKind: 'attendance',
    sourceId: attendancePeriodId,
  );
}

/// Calculates a company-authorized lateness deduction by prorating monthly
/// pay over the scheduled work minutes in the period. This calculation is
/// available only after an effective company policy is recorded.
PayrollLine? calculateLatenessDeduction({
  required int lateMinutes,
  required int requiredWorkMinutes,
  required int baseSalaryMinor,
  required String currency,
  required String attendancePeriodId,
}) {
  if (lateMinutes <= 0) return null;
  if (requiredWorkMinutes <= 0 ||
      lateMinutes > requiredWorkMinutes ||
      baseSalaryMinor <= 0 ||
      attendancePeriodId.isEmpty ||
      !RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
    return null;
  }
  final numerator = BigInt.from(baseSalaryMinor) * BigInt.from(lateMinutes);
  final denominator = BigInt.from(requiredWorkMinutes);
  final amount =
      (numerator * BigInt.two + denominator) ~/ (denominator * BigInt.two);
  if (amount <= BigInt.zero || amount > BigInt.from(0x7fffffffffffffff)) {
    return null;
  }
  return PayrollLine(
    code: 'lateness_deduction',
    kind: PayrollLineKind.deduction,
    currency: currency,
    amountMinor: amount.toInt(),
    sourceKind: 'attendance',
    sourceId: attendancePeriodId,
  );
}

/// Calculates a company-authorized early-departure deduction by prorating
/// monthly pay over the scheduled work minutes in the period.
PayrollLine? calculateEarlyDepartureDeduction({
  required int earlyMinutes,
  required int requiredWorkMinutes,
  required int baseSalaryMinor,
  required String currency,
  required String attendancePeriodId,
}) {
  if (earlyMinutes <= 0) return null;
  if (requiredWorkMinutes <= 0 ||
      earlyMinutes > requiredWorkMinutes ||
      baseSalaryMinor <= 0 ||
      attendancePeriodId.isEmpty ||
      !RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
    return null;
  }
  final numerator = BigInt.from(baseSalaryMinor) * BigInt.from(earlyMinutes);
  final denominator = BigInt.from(requiredWorkMinutes);
  final amount =
      (numerator * BigInt.two + denominator) ~/ (denominator * BigInt.two);
  if (amount <= BigInt.zero || amount > BigInt.from(0x7fffffffffffffff)) {
    return null;
  }
  return PayrollLine(
    code: 'early_departure_deduction',
    kind: PayrollLineKind.deduction,
    currency: currency,
    amountMinor: amount.toInt(),
    sourceKind: 'attendance',
    sourceId: attendancePeriodId,
  );
}



