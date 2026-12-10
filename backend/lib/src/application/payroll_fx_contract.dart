/// Payroll periods for which an FX policy may be configured.
///
/// The FX date is deliberately supplied by the caller. This contract does not
/// infer whether a company means period start, period end, payment date, or any
/// other valuation date.
enum PayrollFxPeriodKind { fullMonth, day28To27 }

/// A calendar-date range used by payroll FX policy.
final class PayrollFxPeriod {
  const PayrollFxPeriod._({
    required this.kind,
    required this.startsOn,
    required this.endsOn,
  });

  final PayrollFxPeriodKind kind;
  final DateTime startsOn;
  final DateTime endsOn;

  static PayrollFxPeriod? create({
    required PayrollFxPeriodKind kind,
    required DateTime startsOn,
    required DateTime endsOn,
  }) {
    final start = _calendarDate(startsOn);
    final end = _calendarDate(endsOn);
    if (start == null || end == null) return null;

    final supported = switch (kind) {
      PayrollFxPeriodKind.fullMonth =>
        start.day == 1 &&
            _sameCalendarDate(end, DateTime(start.year, start.month + 1, 0)),
      PayrollFxPeriodKind.day28To27 =>
        start.day == 28 &&
            _sameCalendarDate(end, DateTime(start.year, start.month + 1, 27)),
    };
    if (!supported) return null;
    return PayrollFxPeriod._(kind: kind, startsOn: start, endsOn: end);
  }
}

/// A policy-approved, sourced and snapshotted FX quote.
///
/// The rational rate means [targetCurrency] major units per [sourceCurrency]
/// major unit. USD and LBP quotes remain directional and are never combined by
/// this contract. Approval and the snapshot's provenance are explicit inputs;
/// this model does not establish who may approve a quote or which source is
/// legally authoritative.
final class PayrollFxQuote {
  const PayrollFxQuote({
    required this.sourceCurrency,
    required this.targetCurrency,
    required this.rateNumerator,
    required this.rateDenominator,
    required this.effectiveOn,
    required this.source,
    required this.sourceReference,
    required this.approved,
    required this.snapshotId,
    required this.snapshotCapturedAt,
    required this.snapshotDigest,
  });

  final String sourceCurrency;
  final String targetCurrency;
  final int rateNumerator;
  final int rateDenominator;
  final DateTime effectiveOn;
  final String source;
  final String sourceReference;
  final bool approved;
  final String snapshotId;
  final DateTime snapshotCapturedAt;
  final String snapshotDigest;

  bool get hasValidShape =>
      _supportedCurrency(sourceCurrency) &&
      _supportedCurrency(targetCurrency) &&
      sourceCurrency != targetCurrency &&
      rateNumerator > 0 &&
      rateDenominator > 0 &&
      _calendarDate(effectiveOn) != null &&
      source.trim().isNotEmpty &&
      sourceReference.trim().isNotEmpty &&
      snapshotId.trim().isNotEmpty &&
      snapshotDigest.trim().isNotEmpty;
}

enum PayrollFxResolutionStatus {
  resolved,
  policyDateRequired,
  unsupportedCurrencyPair,
  noApprovedEffectiveQuote,
  ambiguousApprovedQuotes,
}

/// Resolution result. A missing/ambiguous policy never falls back to a rate.
final class PayrollFxResolution {
  const PayrollFxResolution._({required this.status, this.quote});

  final PayrollFxResolutionStatus status;
  final PayrollFxQuote? quote;

  bool get isResolved =>
      status == PayrollFxResolutionStatus.resolved && quote != null;
}

/// Resolves only quotes that exactly match the caller's policy-selected date.
///
/// Supplying a null [fxDate] asks for policy and therefore cannot return a
/// quote. Same-currency amounts need no FX quote and are outside this contract.
PayrollFxResolution resolvePayrollFxQuote({
  required String sourceCurrency,
  required String targetCurrency,
  required DateTime? fxDate,
  required Iterable<PayrollFxQuote> quotes,
}) {
  final source = sourceCurrency.trim().toUpperCase();
  final target = targetCurrency.trim().toUpperCase();
  if (!_supportedCurrency(source) ||
      !_supportedCurrency(target) ||
      source == target) {
    return const PayrollFxResolution._(
      status: PayrollFxResolutionStatus.unsupportedCurrencyPair,
    );
  }
  if (fxDate == null) {
    return const PayrollFxResolution._(
      status: PayrollFxResolutionStatus.policyDateRequired,
    );
  }
  final date = _calendarDate(fxDate);
  if (date == null) {
    return const PayrollFxResolution._(
      status: PayrollFxResolutionStatus.policyDateRequired,
    );
  }

  final effective = quotes.where((quote) {
    final effectiveOn = _calendarDate(quote.effectiveOn);
    return quote.approved &&
        quote.hasValidShape &&
        quote.sourceCurrency.trim().toUpperCase() == source &&
        quote.targetCurrency.trim().toUpperCase() == target &&
        effectiveOn != null &&
        effectiveOn == date;
  }).toList(growable: false);
  if (effective.isEmpty) {
    return const PayrollFxResolution._(
      status: PayrollFxResolutionStatus.noApprovedEffectiveQuote,
    );
  }

  // A same-date tie is ambiguous even if one record was captured later;
  // capture time is evidence, not permission to choose a preferred quote.
  if (effective.length != 1) {
    return const PayrollFxResolution._(
      status: PayrollFxResolutionStatus.ambiguousApprovedQuotes,
    );
  }
  return PayrollFxResolution._(
    status: PayrollFxResolutionStatus.resolved,
    quote: effective.single,
  );
}

bool _supportedCurrency(String currency) =>
    currency == 'USD' || currency == 'LBP';

DateTime? _calendarDate(DateTime value) {
  if (value.hour != 0 ||
      value.minute != 0 ||
      value.second != 0 ||
      value.millisecond != 0 ||
      value.microsecond != 0) {
    return null;
  }
  return DateTime.utc(value.year, value.month, value.day);
}

bool _sameCalendarDate(DateTime left, DateTime right) =>
    left.year == right.year &&
    left.month == right.month &&
    left.day == right.day;
