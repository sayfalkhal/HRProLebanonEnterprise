const overtimeFactorScale = 10000;

enum OvertimeDayCategory {
  workday('workday'),
  weeklyRest('weekly_rest'),
  companyHoliday('company_holiday');

  const OvertimeDayCategory(this.key);

  final String key;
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
  final categories = OvertimeDayCategory.values;
  if (value is! Map<String, dynamic> ||
      value.keys.any(
        (key) => !categories.any((category) => category.key == key),
      )) {
    throw const FormatException('Invalid overtime multiplier categories');
  }
  final factors = <String, String>{};
  for (final category in categories) {
    final factor = overtimeFactorBasisPoints(value[category.key]);
    if (factor != overtimeFactorScale) {
      factors[category.key] = overtimeDecimal(factor);
    }
  }
  return factors;
}
