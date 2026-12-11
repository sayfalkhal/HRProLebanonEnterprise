import 'payroll_calculator.dart';

/// One source amount to include in a pure currency-rounding comparison.
///
/// [reference] must identify the source line within this calculation. The
/// engine rejects duplicate references so the same line cannot be counted
/// twice in one batch.
final class PayrollCurrencyRoundingEntry {
  const PayrollCurrencyRoundingEntry({
    required this.reference,
    required this.amountMinor,
  });

  final String reference;
  final int amountMinor;
}

/// The independently rounded conversion for one source line.
final class PayrollCurrencyRoundedEntry {
  const PayrollCurrencyRoundedEntry({
    required this.reference,
    required this.sourceAmountMinor,
    required this.targetAmountMinor,
  });

  final String reference;
  final int sourceAmountMinor;
  final int targetAmountMinor;
}

/// Diagnostic result comparing line-by-line rounding with aggregate rounding.
///
/// [adjustmentMinor] is the aggregate-rounded amount minus the sum of the
/// independently rounded line amounts, in target currency minor units. It is
/// a diagnostic only; callers own posting and idempotency.
final class PayrollCurrencyRoundingResult {
  PayrollCurrencyRoundingResult._({
    required this.sourceCurrency,
    required this.targetCurrency,
    required this.rateNumerator,
    required this.rateDenominator,
    required this.sourceTotalMinor,
    required this.lineRoundedTotalMinor,
    required this.aggregateRoundedMinor,
    required this.adjustmentMinor,
    required List<PayrollCurrencyRoundedEntry> entries,
  }) : entries = List.unmodifiable(entries);

  final String sourceCurrency;
  final String targetCurrency;

  /// Explicit target-minor-units per source-minor-unit rational factor.
  final int rateNumerator;
  final int rateDenominator;

  final int sourceTotalMinor;
  final int lineRoundedTotalMinor;
  final int aggregateRoundedMinor;

  /// Signed target minor units: aggregate rounding minus line rounding.
  final int adjustmentMinor;
  final List<PayrollCurrencyRoundedEntry> entries;
}

/// Compares explicit-rational, half-up conversions without posting an entry.
///
/// The caller supplies the directional conversion factor as target minor units
/// per source minor unit, with its scale already normalized for the two
/// currencies' stored minor units. No rate lookup, conversion policy, default
/// rate, or persistence is performed here. Each line and aggregate use the
/// existing payroll half-up rational conversion primitive for USD-to-LBP. For
/// LBP-to-USD, the same half-up arithmetic is applied directly because the
/// existing helper is specifically documented for an LBP result. The caller
/// may use the signed difference in a separately authorized settlement flow.
///
/// Returns null for invalid values, duplicate source references, or any
/// source/target total that cannot be represented by the current int64 money
/// contract. BigInt is used for every sum and intermediate calculation.
PayrollCurrencyRoundingResult? reconcilePayrollCurrencyRounding({
  required String sourceCurrency,
  required String targetCurrency,
  required int rateNumerator,
  required int rateDenominator,
  required Iterable<PayrollCurrencyRoundingEntry> entries,
}) {
  const maxMinor = 0x7fffffffffffffff;
  final supportedPair = (sourceCurrency == 'USD' && targetCurrency == 'LBP') ||
      (sourceCurrency == 'LBP' && targetCurrency == 'USD');
  if (!supportedPair || rateNumerator <= 0 || rateDenominator <= 0) {
    return null;
  }

  final seenReferences = <String>{};
  final roundedEntries = <PayrollCurrencyRoundedEntry>[];
  var sourceTotal = BigInt.zero;
  var lineRoundedTotal = BigInt.zero;
  for (final entry in entries) {
    final reference = entry.reference.trim();
    if (reference.isEmpty ||
        !seenReferences.add(reference) ||
        entry.amountMinor < 0) {
      return null;
    }
    sourceTotal += BigInt.from(entry.amountMinor);
    if (sourceTotal > BigInt.from(maxMinor)) return null;

    // The existing helper performs exact BigInt rational arithmetic and
    // half-up rounding. Here the explicit factor is already expressed in
    // target-minor/source-minor units, so no currency exponent is inferred.
    final rounded = _roundConvertedMinor(
      amountMinor: entry.amountMinor,
      sourceCurrency: sourceCurrency,
      targetCurrency: targetCurrency,
      rateNumerator: rateNumerator,
      rateDenominator: rateDenominator,
    );
    if (rounded == null) return null;
    lineRoundedTotal += BigInt.from(rounded);
    if (lineRoundedTotal > BigInt.from(maxMinor)) return null;
    roundedEntries.add(
      PayrollCurrencyRoundedEntry(
        reference: entry.reference,
        sourceAmountMinor: entry.amountMinor,
        targetAmountMinor: rounded,
      ),
    );
  }

  final sourceTotalMinor = sourceTotal.toInt();
  final aggregateRounded = _roundConvertedMinor(
    amountMinor: sourceTotalMinor,
    sourceCurrency: sourceCurrency,
    targetCurrency: targetCurrency,
    rateNumerator: rateNumerator,
    rateDenominator: rateDenominator,
  );
  if (aggregateRounded == null) return null;

  final adjustment = BigInt.from(aggregateRounded) - lineRoundedTotal;
  if (adjustment < BigInt.from(-maxMinor) ||
      adjustment > BigInt.from(maxMinor)) {
    return null;
  }

  return PayrollCurrencyRoundingResult._(
    sourceCurrency: sourceCurrency,
    targetCurrency: targetCurrency,
    rateNumerator: rateNumerator,
    rateDenominator: rateDenominator,
    sourceTotalMinor: sourceTotalMinor,
    lineRoundedTotalMinor: lineRoundedTotal.toInt(),
    aggregateRoundedMinor: aggregateRounded,
    adjustmentMinor: adjustment.toInt(),
    entries: roundedEntries,
  );
}

int? _roundConvertedMinor({
  required int amountMinor,
  required String sourceCurrency,
  required String targetCurrency,
  required int rateNumerator,
  required int rateDenominator,
}) {
  if (amountMinor < 0 || rateNumerator <= 0 || rateDenominator <= 0) {
    return null;
  }
  if (sourceCurrency == 'USD' && targetCurrency == 'LBP') {
    return payrollTaxCurrencyToLbpMinor(
      amountMinor: amountMinor,
      lbpPerCurrencyUnitNumerator: rateNumerator,
      lbpPerCurrencyUnitDenominator: rateDenominator,
    );
  }
  if (sourceCurrency != 'LBP' || targetCurrency != 'USD') return null;

  const maxMinor = 0x7fffffffffffffff;
  final numerator = BigInt.from(amountMinor) * BigInt.from(rateNumerator);
  final denominator = BigInt.from(rateDenominator);
  final converted =
      (numerator + denominator ~/ BigInt.two) ~/ denominator;
  if (converted > BigInt.from(maxMinor)) return null;
  return converted.toInt();
}
