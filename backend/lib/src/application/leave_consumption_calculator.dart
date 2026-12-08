/// The fixed-point scale for leave consumption values: one million micros per
/// policy unit. Values are aggregated without floating-point arithmetic or
/// implicit rounding.
const int leaveConsumptionMicrosPerUnit = 1000000;

/// Explicit company leave policy inputs needed by the pure calculator.
///
/// The calculator does not infer a unit conversion, schedule, calendar, request
/// state, or legal rule. A non-consuming policy produces zero after validating
/// the supplied daily facts.
final class LeaveConsumptionPolicy {
  const LeaveConsumptionPolicy({
    required this.unitCode,
    required this.consumesBalance,
  });

  final String unitCode;
  final bool consumesBalance;
}

/// A documented, daily quantity already expressed in the policy's unit.
///
/// [quantityMicros] is an integer count of millionths of [unitCode], avoiding
/// doubles and leaving any schedule-to-unit conversion to a future caller with
/// explicit schedule facts and an explicit conversion rule.
final class LeaveConsumptionDayFact {
  const LeaveConsumptionDayFact({
    required this.date,
    required this.quantityMicros,
    required this.unitCode,
  });

  /// A civil date in canonical `YYYY-MM-DD` form, without a time or timezone.
  final String date;
  final int quantityMicros;
  final String unitCode;
}

/// Exact aggregate quantity in millionths of [unitCode].
final class LeaveConsumptionResult {
  const LeaveConsumptionResult({
    required this.quantityMicros,
    required this.unitCode,
  });

  final BigInt quantityMicros;
  final String unitCode;

  /// A decimal representation with trailing fractional zeroes removed.
  String get decimalQuantity {
    final whole = quantityMicros ~/ BigInt.from(leaveConsumptionMicrosPerUnit);
    final fraction = (quantityMicros % BigInt.from(leaveConsumptionMicrosPerUnit))
        .toString()
        .padLeft(6, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return fraction.isEmpty ? '$whole' : '$whole.$fraction';
  }
}

/// Adds explicit daily quantities without interpreting dates or policy.
///
/// Empty input, noncanonical/invalid dates, duplicate dates, mismatched units,
/// blank unit codes, or negative quantities are rejected. The output is exact
/// to the six-decimal fixed-point input scale and uses [BigInt] for the total.
LeaveConsumptionResult calculateLeaveConsumption(
  Iterable<LeaveConsumptionDayFact> dailyFacts,
  LeaveConsumptionPolicy policy,
) {
  _validateUnitCode(policy.unitCode, 'policy.unitCode');

  final seenDates = <String>{};
  var factCount = 0;
  var totalMicros = BigInt.zero;

  for (final fact in dailyFacts) {
    factCount++;
    _validateDate(fact.date);
    if (!seenDates.add(fact.date)) {
      throw ArgumentError.value(fact.date, 'dailyFacts.date', 'Duplicate date');
    }
    _validateUnitCode(fact.unitCode, 'dailyFacts.unitCode');
    if (fact.unitCode != policy.unitCode) {
      throw ArgumentError.value(
        fact.unitCode,
        'dailyFacts.unitCode',
        'Daily fact unit must match the policy unit',
      );
    }
    if (fact.quantityMicros < 0) {
      throw ArgumentError.value(
        fact.quantityMicros,
        'dailyFacts.quantityMicros',
        'Quantity cannot be negative',
      );
    }
    if (policy.consumesBalance) {
      totalMicros += BigInt.from(fact.quantityMicros);
    }
  }

  if (factCount == 0) {
    throw ArgumentError.value(dailyFacts, 'dailyFacts', 'At least one day is required');
  }

  return LeaveConsumptionResult(
    quantityMicros: totalMicros,
    unitCode: policy.unitCode,
  );
}

void _validateUnitCode(String value, String name) {
  if (value.isEmpty || value.trim() != value) {
    throw ArgumentError.value(value, name, 'Unit code must be nonblank and trimmed');
  }
}

void _validateDate(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) {
    throw ArgumentError.value(value, 'dailyFacts.date', 'Expected YYYY-MM-DD');
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (year < 1 || month < 1 || month > 12 || day < 1) {
    throw ArgumentError.value(value, 'dailyFacts.date', 'Invalid calendar date');
  }
  final leapYear = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
  final daysInMonth = switch (month) {
    2 => leapYear ? 29 : 28,
    4 || 6 || 9 || 11 => 30,
    _ => 31,
  };
  if (day > daysInMonth) {
    throw ArgumentError.value(value, 'dailyFacts.date', 'Invalid calendar date');
  }
}
