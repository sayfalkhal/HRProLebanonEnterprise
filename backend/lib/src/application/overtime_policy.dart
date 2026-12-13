const overtimeFactorScale = 10000;

enum OvertimeDayCategory {
  workday('workday'),
  weeklyRest('weekly_rest'),
  companyHoliday('company_holiday');

  const OvertimeDayCategory(this.key);

  final String key;

  static OvertimeDayCategory? fromKey(Object? key) {
    for (final category in values) {
      if (category.key == key) return category;
    }
    return null;
  }
}

/// Resolves the multiplier category using the attendance day classification.
///
/// An applicable holiday takes precedence over a scheduled weekly rest day.
/// This includes an applicable public-reference holiday; unresolved or
/// inapplicable references must be passed as false.
OvertimeDayCategory overtimeDayCategory({
  required bool isApplicableHoliday,
  required bool hasSchedule,
  required bool isWorkday,
}) {
  if (isApplicableHoliday) return OvertimeDayCategory.companyHoliday;
  if (hasSchedule && !isWorkday) return OvertimeDayCategory.weeklyRest;
  return OvertimeDayCategory.workday;
}

final _factorPattern = RegExp(r'^([0-9]{1,3})(?:\.([0-9]{1,4}))?$');

int overtimeFactorBasisPoints(Object? value) {
  if (value == null) return overtimeFactorScale;
  final match = value is String
      ? _factorPattern.firstMatch(value.trim())
      : null;
  if (match == null) throw const FormatException('Invalid overtime multiplier');
  final whole = int.parse(match[1]!);
  final fraction = int.parse((match[2] ?? '').padRight(4, '0'));
  final basisPoints = whole * overtimeFactorScale + fraction;
  if (basisPoints == 0) {
    throw const FormatException('Overtime multiplier must be positive');
  }
  return basisPoints;
}

/// Parses a configured factor for a payment decision.
///
/// Unlike [overtimeFactorBasisPoints], this rejects missing policy instead of
/// treating it as the neutral calculation factor of 1.0.
int requiredOvertimeFactorBasisPoints(Object? value) {
  if (value == null) {
    throw const FormatException('Missing overtime multiplier policy');
  }
  return overtimeFactorBasisPoints(value);
}

String overtimeDecimal(int units) {
  final whole = units ~/ overtimeFactorScale;
  final fraction = units % overtimeFactorScale;
  if (fraction == 0) return '$whole';
  final digits = fraction
      .toString()
      .padLeft(4, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return '$whole.$digits';
}

Map<String, String> normalizeOvertimeFactors(Object? value) {
  if (value == null) return const {};
  if (value is! Map<String, dynamic> ||
      value.keys.any((key) => OvertimeDayCategory.fromKey(key) == null)) {
    throw const FormatException('Invalid overtime multiplier categories');
  }
  final factors = <String, String>{};
  for (final category in OvertimeDayCategory.values) {
    final factor = overtimeFactorBasisPoints(value[category.key]);
    if (factor != overtimeFactorScale) {
      factors[category.key] = overtimeDecimal(factor);
    }
  }
  return factors;
}
