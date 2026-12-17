/// The fixed-point scale for leave consumption values: one million micros per
/// policy unit. Values are aggregated without floating-point arithmetic or
/// implicit rounding.
const int leaveConsumptionMicrosPerUnit = 1000000;
const Set<String> _supportedLeaveConsumptionUnits = {'days', 'hours', 'minutes'};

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

/// Adds explicit daily quantities without interpreting schedules or policy.
///
/// Every calendar date in the inclusive request period must have exactly one
/// fact. Empty input, invalid ranges, missing or out-of-period dates, duplicate
/// dates, unsupported or mismatched units, and negative quantities are
/// rejected. The output is exact to the six-decimal fixed-point input scale
/// and uses [BigInt] for the total.
LeaveConsumptionResult calculateLeaveConsumption(
  Iterable<LeaveConsumptionDayFact> dailyFacts,
  LeaveConsumptionPolicy policy, {
  required String requestStartDate,
  required String requestEndDate,
}) {
  _validateSupportedUnitCode(policy.unitCode, 'policy.unitCode');
  final startOrdinal = _dateOrdinal(requestStartDate, 'requestStartDate');
  final endOrdinal = _dateOrdinal(requestEndDate, 'requestEndDate');
  if (endOrdinal < startOrdinal) {
    throw ArgumentError.value(
      requestEndDate,
      'requestEndDate',
      'Request end date must not be before its start date',
    );
  }
  final expectedDayCount = endOrdinal - startOrdinal + 1;

  final seenDates = <String>{};
  final seenOrdinals = <int>{};
  var factCount = 0;
  var totalMicros = BigInt.zero;

  for (final fact in dailyFacts) {
    factCount++;
    final ordinal = _dateOrdinal(fact.date, 'dailyFacts.date');
    if (!seenDates.add(fact.date)) {
      throw ArgumentError.value(fact.date, 'dailyFacts.date', 'Duplicate date');
    }
    if (ordinal < startOrdinal || ordinal > endOrdinal) {
      throw ArgumentError.value(
        fact.date,
        'dailyFacts.date',
        'Daily fact date is outside the request period',
      );
    }
    seenOrdinals.add(ordinal);
    _validateSupportedUnitCode(fact.unitCode, 'dailyFacts.unitCode');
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
    if (policy.unitCode == 'minutes' &&
        fact.quantityMicros % leaveConsumptionMicrosPerUnit != 0) {
      throw ArgumentError.value(
        fact.quantityMicros,
        'dailyFacts.quantityMicros',
        'Minute quantities must be whole minutes',
      );
    }
    if (policy.consumesBalance) {
      totalMicros += BigInt.from(fact.quantityMicros);
    }
  }

  if (factCount == 0) {
    throw ArgumentError.value(dailyFacts, 'dailyFacts', 'At least one day is required');
  }
  if (seenOrdinals.length != expectedDayCount) {
    throw ArgumentError.value(
      dailyFacts,
      'dailyFacts',
      'Every date in the request period must have a daily fact',
    );
  }

  return LeaveConsumptionResult(
    quantityMicros: totalMicros,
    unitCode: policy.unitCode,
  );
}

void _validateSupportedUnitCode(String value, String name) {
  if (value.isEmpty || value.trim() != value) {
    throw ArgumentError.value(value, name, 'Unit code must be nonblank and trimmed');
  }
  if (!_supportedLeaveConsumptionUnits.contains(value)) {
    throw ArgumentError.value(value, name, 'Unsupported leave consumption unit');
  }
}

int _dateOrdinal(String value, String name) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) {
    throw ArgumentError.value(value, name, 'Expected YYYY-MM-DD');
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (year < 1 || month < 1 || month > 12 || day < 1) {
    throw ArgumentError.value(value, name, 'Invalid calendar date');
  }
  final leapYear = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
  final daysInMonth = switch (month) {
    2 => leapYear ? 29 : 28,
    4 || 6 || 9 || 11 => 30,
    _ => 31,
  };
  if (day > daysInMonth) {
    throw ArgumentError.value(value, name, 'Invalid calendar date');
  }
  final yearBefore = year - 1;
  const daysBeforeMonth = [
    0,
    31,
    59,
    90,
    120,
    151,
    181,
    212,
    243,
    273,
    304,
    334,
  ];
  final leapAdjustment = month > 2 && leapYear ? 1 : 0;
  return yearBefore * 365 +
      yearBefore ~/ 4 -
      yearBefore ~/ 100 +
      yearBefore ~/ 400 +
      daysBeforeMonth[month - 1] +
      leapAdjustment +
      day;
}

