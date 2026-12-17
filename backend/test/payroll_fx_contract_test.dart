import 'package:hrpro_backend/src/application/payroll_fx_contract.dart';
import 'package:test/test.dart';

void main() {
  group('payroll FX period contract', () {
    test('accepts a full calendar month, including February in a leap year', () {
      final period = PayrollFxPeriod.create(
        kind: PayrollFxPeriodKind.fullMonth,
        startsOn: DateTime.utc(2028, 2, 1),
        endsOn: DateTime.utc(2028, 2, 29),
      );

      expect(period, isNotNull);
      expect(period!.startsOn, DateTime.utc(2028, 2, 1));
      expect(period.endsOn, DateTime.utc(2028, 2, 29));
    });

    test('accepts a 28–27 period across a month and year boundary', () {
      final period = PayrollFxPeriod.create(
        kind: PayrollFxPeriodKind.day28To27,
        startsOn: DateTime.utc(2026, 12, 28),
        endsOn: DateTime.utc(2027, 1, 27),
      );

      expect(period, isNotNull);
      expect(period!.startsOn, DateTime.utc(2026, 12, 28));
      expect(period.endsOn, DateTime.utc(2027, 1, 27));
    });

    test('rejects dates that do not match the selected period kind', () {
      expect(
        PayrollFxPeriod.create(
          kind: PayrollFxPeriodKind.fullMonth,
          startsOn: DateTime.utc(2026, 1, 28),
          endsOn: DateTime.utc(2026, 2, 27),
        ),
        isNull,
      );
      expect(
        PayrollFxPeriod.create(
          kind: PayrollFxPeriodKind.day28To27,
          startsOn: DateTime.utc(2026, 1, 28),
          endsOn: DateTime.utc(2026, 2, 28),
        ),
        isNull,
      );
    });
  });

  group('policy-selected FX quote resolution', () {
    test('preserves provenance for the approved quote effective on the policy date', () {
      final older = _quote(
        effectiveOn: DateTime.utc(2026, 1, 1),
        sourceReference: 'synthetic Jan rate',
        snapshotId: 'snapshot-jan',
      );
      final selected = _quote(
        effectiveOn: DateTime.utc(2026, 2, 28),
        source: 'Synthetic board bulletin',
        sourceReference: 'synthetic Feb rate',
        snapshotId: 'snapshot-feb',
        snapshotDigest: 'sha256:synthetic-feb',
      );

      final result = resolvePayrollFxQuote(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        fxDate: DateTime.utc(2026, 2, 28),
        quotes: [older, selected],
      );

      expect(result.status, PayrollFxResolutionStatus.resolved);
      expect(result.quote, same(selected));
      expect(result.quote!.effectiveOn, DateTime.utc(2026, 2, 28));
      expect(result.quote!.source, 'Synthetic board bulletin');
      expect(result.quote!.sourceReference, 'synthetic Feb rate');
      expect(result.quote!.snapshotId, 'snapshot-feb');
      expect(result.quote!.snapshotCapturedAt, DateTime.utc(2026, 2, 2));
      expect(result.quote!.snapshotDigest, 'sha256:synthetic-feb');
      expect(result.quote!.rateNumerator, 89500);
      expect(result.quote!.rateDenominator, 1);
    });

    test('does not use a future-effective or unapproved quote', () {
      final future = _quote(effectiveOn: DateTime.utc(2026, 3, 1));
      final unapproved = _quote(
        effectiveOn: DateTime.utc(2026, 2, 1),
        approved: false,
      );

      final result = resolvePayrollFxQuote(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        fxDate: DateTime.utc(2026, 2, 28),
        quotes: [future, unapproved],
      );

      expect(
        result.status,
        PayrollFxResolutionStatus.noApprovedEffectiveQuote,
      );
      expect(result.quote, isNull);
    });

    test('does not fall back to an earlier effective quote', () {
      final earlier = _quote(effectiveOn: DateTime.utc(2026, 2, 1));

      final result = resolvePayrollFxQuote(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        fxDate: DateTime.utc(2026, 2, 28),
        quotes: [earlier],
      );

      expect(
        result.status,
        PayrollFxResolutionStatus.noApprovedEffectiveQuote,
      );
      expect(result.quote, isNull);
    });

    test('requires policy to supply the FX date and does not guess one', () {
      final result = resolvePayrollFxQuote(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        fxDate: null,
        quotes: [_quote()],
      );

      expect(result.status, PayrollFxResolutionStatus.policyDateRequired);
      expect(result.isResolved, isFalse);
      expect(result.quote, isNull);
    });

    test('keeps currency direction separate and rejects unsupported pairs', () {
      final usdToLbp = resolvePayrollFxQuote(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        fxDate: DateTime.utc(2026, 2, 28),
        quotes: [_quote()],
      );
      final reversed = resolvePayrollFxQuote(
        sourceCurrency: 'LBP',
        targetCurrency: 'USD',
        fxDate: DateTime.utc(2026, 2, 28),
        quotes: [_quote()],
      );
      final unsupported = resolvePayrollFxQuote(
        sourceCurrency: 'EUR',
        targetCurrency: 'LBP',
        fxDate: DateTime.utc(2026, 2, 28),
        quotes: [_quote()],
      );

      expect(usdToLbp.status, PayrollFxResolutionStatus.resolved);
      expect(reversed.status, PayrollFxResolutionStatus.noApprovedEffectiveQuote);
      expect(unsupported.status, PayrollFxResolutionStatus.unsupportedCurrencyPair);
      expect(
        resolvePayrollFxQuote(
          sourceCurrency: 'USD',
          targetCurrency: 'USD',
          fxDate: DateTime.utc(2026, 2, 28),
          quotes: const [],
        ).status,
        PayrollFxResolutionStatus.unsupportedCurrencyPair,
      );
    });

    test('fails closed when multiple approved quotes tie on effective date', () {
      final first = _quote(snapshotId: 'snapshot-a');
      final second = _quote(snapshotId: 'snapshot-b');

      final result = resolvePayrollFxQuote(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        fxDate: DateTime.utc(2026, 2, 28),
        quotes: [first, second],
      );

      expect(result.status, PayrollFxResolutionStatus.ambiguousApprovedQuotes);
      expect(result.quote, isNull);
    });

    test('rejects a quote without its source or snapshot evidence', () {
      final malformed = _quote(sourceReference: ' ', snapshotDigest: '');

      final result = resolvePayrollFxQuote(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        fxDate: DateTime.utc(2026, 2, 28),
        quotes: [malformed],
      );

      expect(result.status, PayrollFxResolutionStatus.noApprovedEffectiveQuote);
      expect(malformed.hasValidShape, isFalse);
    });
  });
}

PayrollFxQuote _quote({
  DateTime? effectiveOn,
  String source = 'Synthetic FX source',
  String sourceReference = 'synthetic policy-approved quote',
  bool approved = true,
  String snapshotId = 'snapshot-default',
  String snapshotDigest = 'sha256:synthetic-default',
}) => PayrollFxQuote(
  sourceCurrency: 'USD',
  targetCurrency: 'LBP',
  rateNumerator: 89500,
  rateDenominator: 1,
  effectiveOn: effectiveOn ?? DateTime.utc(2026, 2, 28),
  source: source,
  sourceReference: sourceReference,
  approved: approved,
  snapshotId: snapshotId,
  snapshotCapturedAt: DateTime.utc(2026, 2, 2),
  snapshotDigest: snapshotDigest,
);
