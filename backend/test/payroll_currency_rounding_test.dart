import 'package:hrpro_backend/src/application/payroll_currency_rounding.dart';
import 'package:test/test.dart';

void main() {
  const maxMinor = 0x7fffffffffffffff;

  group('explicit currency rounding reconciliation', () {
    test('treats an empty batch as a zero diagnostic no-op', () {
      final result = reconcilePayrollCurrencyRounding(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        rateNumerator: 1,
        rateDenominator: 1,
        entries: const [],
      );

      expect(result, isNotNull);
      expect(result!.sourceTotalMinor, 0);
      expect(result.lineRoundedTotalMinor, 0);
      expect(result.aggregateRoundedMinor, 0);
      expect(result.adjustmentMinor, 0);
      expect(result.entries, isEmpty);
    });

    test('uses the existing half-up rule for a half minor unit', () {
      final result = reconcilePayrollCurrencyRounding(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        rateNumerator: 1,
        rateDenominator: 2,
        entries: const [
          PayrollCurrencyRoundingEntry(reference: 'line-1', amountMinor: 1),
        ],
      );

      expect(result, isNotNull);
      expect(result!.entries.single.targetAmountMinor, 1);
      expect(result.aggregateRoundedMinor, 1);
      expect(result.adjustmentMinor, 0);
    });

    test(
      'reports a negative delta for per-line rounding excess',
      () {
        final result = reconcilePayrollCurrencyRounding(
          sourceCurrency: 'USD',
          targetCurrency: 'LBP',
          rateNumerator: 1,
          rateDenominator: 2,
          entries: const [
            PayrollCurrencyRoundingEntry(reference: 'line-1', amountMinor: 1),
            PayrollCurrencyRoundingEntry(reference: 'line-2', amountMinor: 1),
          ],
        );

        expect(result, isNotNull);
        expect(result!.lineRoundedTotalMinor, 2);
        expect(result.aggregateRoundedMinor, 1);
        expect(result.adjustmentMinor, -1);
      },
    );

    test('preserves fractional remainders until aggregate rounding', () {
      final result = reconcilePayrollCurrencyRounding(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        rateNumerator: 1,
        rateDenominator: 3,
        entries: const [
          PayrollCurrencyRoundingEntry(reference: 'line-1', amountMinor: 1),
          PayrollCurrencyRoundingEntry(reference: 'line-2', amountMinor: 1),
          PayrollCurrencyRoundingEntry(reference: 'line-3', amountMinor: 1),
        ],
      );

      expect(result, isNotNull);
      expect(result!.lineRoundedTotalMinor, 0);
      expect(result.aggregateRoundedMinor, 1);
      expect(result.adjustmentMinor, 1);
    });

    test(
      'returns the signed delta as a diagnostic without changing inputs',
      () {
        const entries = [
          PayrollCurrencyRoundingEntry(reference: 'a', amountMinor: 1),
          PayrollCurrencyRoundingEntry(reference: 'b', amountMinor: 1),
          PayrollCurrencyRoundingEntry(reference: 'c', amountMinor: 1),
        ];
        final result = reconcilePayrollCurrencyRounding(
          sourceCurrency: 'USD',
          targetCurrency: 'LBP',
          rateNumerator: 1,
          rateDenominator: 3,
          entries: entries,
        );

        expect(result, isNotNull);
        expect(
          result!.adjustmentMinor,
          result.aggregateRoundedMinor - result.lineRoundedTotalMinor,
        );
        expect(entries.map((entry) => entry.amountMinor).toList(), [1, 1, 1]);
        expect(
          entries.map((entry) => entry.reference).toList(),
          ['a', 'b', 'c'],
        );
      },
    );

    test('keeps explicit USD to LBP and LBP to USD factors directional', () {
      // Synthetic factors demonstrate directionality; they are not FX rates.
      final usdToLbp = reconcilePayrollCurrencyRounding(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        rateNumerator: 3,
        rateDenominator: 2,
        entries: const [
          PayrollCurrencyRoundingEntry(reference: 'usd', amountMinor: 100),
        ],
      );
      final lbpToUsd = reconcilePayrollCurrencyRounding(
        sourceCurrency: 'LBP',
        targetCurrency: 'USD',
        rateNumerator: 2,
        rateDenominator: 3,
        entries: const [
          PayrollCurrencyRoundingEntry(reference: 'lbp', amountMinor: 150),
        ],
      );

      expect(usdToLbp!.entries.single.targetAmountMinor, 150);
      expect(usdToLbp.sourceCurrency, 'USD');
      expect(usdToLbp.targetCurrency, 'LBP');
      expect(lbpToUsd!.entries.single.targetAmountMinor, 100);
      expect(lbpToUsd.sourceCurrency, 'LBP');
      expect(lbpToUsd.targetCurrency, 'USD');
    });

    test('uses half-up rounding for an LBP to USD half minor unit', () {
      final result = reconcilePayrollCurrencyRounding(
        sourceCurrency: 'LBP',
        targetCurrency: 'USD',
        rateNumerator: 1,
        rateDenominator: 2,
        entries: const [
          PayrollCurrencyRoundingEntry(reference: 'lbp-half', amountMinor: 1),
        ],
      );

      expect(result, isNotNull);
      expect(result!.entries.single.targetAmountMinor, 1);
      expect(result.aggregateRoundedMinor, 1);
      expect(result.adjustmentMinor, 0);
    });

    test('rejects absent or unsupported conversion semantics', () {
      PayrollCurrencyRoundingResult? calculate({
        required String source,
        required String target,
        required int numerator,
        required int denominator,
      }) {
        return reconcilePayrollCurrencyRounding(
          sourceCurrency: source,
          targetCurrency: target,
          rateNumerator: numerator,
          rateDenominator: denominator,
          entries: const [
            PayrollCurrencyRoundingEntry(reference: 'line', amountMinor: 1),
          ],
        );
      }

      expect(
        calculate(source: 'USD', target: 'LBP', numerator: 0, denominator: 1),
        isNull,
      );
      expect(
        calculate(source: 'USD', target: 'LBP', numerator: 1, denominator: 0),
        isNull,
      );
      expect(
        calculate(source: 'USD', target: 'LBP', numerator: 1, denominator: -1),
        isNull,
      );
      expect(
        calculate(source: 'USD', target: 'USD', numerator: 1, denominator: 1),
        isNull,
      );
      expect(
        calculate(source: 'EUR', target: 'LBP', numerator: 1, denominator: 1),
        isNull,
      );
    });

    test('rejects invalid or repeated source line references', () {
      PayrollCurrencyRoundingResult? calculate(
        List<PayrollCurrencyRoundingEntry> entries,
      ) {
        return reconcilePayrollCurrencyRounding(
          sourceCurrency: 'USD',
          targetCurrency: 'LBP',
          rateNumerator: 1,
          rateDenominator: 1,
          entries: entries,
        );
      }

      expect(
        calculate(const [
          PayrollCurrencyRoundingEntry(reference: '', amountMinor: 1),
        ]),
        isNull,
      );
      expect(
        calculate(const [
          PayrollCurrencyRoundingEntry(reference: '   ', amountMinor: 1),
        ]),
        isNull,
      );
      expect(
        calculate(const [
          PayrollCurrencyRoundingEntry(reference: 'line', amountMinor: -1),
        ]),
        isNull,
      );
      expect(
        calculate(const [
          PayrollCurrencyRoundingEntry(reference: 'line', amountMinor: 1),
          PayrollCurrencyRoundingEntry(reference: 'line', amountMinor: 1),
        ]),
        isNull,
      );
      expect(
        calculate(const [
          PayrollCurrencyRoundingEntry(reference: 'line', amountMinor: 1),
          PayrollCurrencyRoundingEntry(reference: ' line ', amountMinor: 1),
        ]),
        isNull,
      );
    });

    test('uses BigInt intermediates and rejects totals outside int64', () {
      final sourceTotalOverflow = reconcilePayrollCurrencyRounding(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        rateNumerator: 1,
        rateDenominator: 1,
        entries: const [
          PayrollCurrencyRoundingEntry(
            reference: 'large',
            amountMinor: maxMinor,
          ),
          PayrollCurrencyRoundingEntry(reference: 'extra', amountMinor: 1),
        ],
      );
      final targetTotalOverflow = reconcilePayrollCurrencyRounding(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        rateNumerator: 2,
        rateDenominator: 1,
        entries: const [
          PayrollCurrencyRoundingEntry(
            reference: 'a',
            amountMinor: maxMinor ~/ 3,
          ),
          PayrollCurrencyRoundingEntry(
            reference: 'b',
            amountMinor: maxMinor ~/ 3,
          ),
        ],
      );

      expect(sourceTotalOverflow, isNull);
      expect(targetTotalOverflow, isNull);
    });

    test('accepts a representable amount exactly at the int64 maximum', () {
      final result = reconcilePayrollCurrencyRounding(
        sourceCurrency: 'USD',
        targetCurrency: 'LBP',
        rateNumerator: 1,
        rateDenominator: 1,
        entries: const [
          PayrollCurrencyRoundingEntry(reference: 'max', amountMinor: maxMinor),
        ],
      );

      expect(result, isNotNull);
      expect(result!.sourceTotalMinor, maxMinor);
      expect(result.lineRoundedTotalMinor, maxMinor);
      expect(result.aggregateRoundedMinor, maxMinor);
      expect(result.adjustmentMinor, 0);
    });

    test('is pure and deterministic across repeated calls', () {
      const entries = [
        PayrollCurrencyRoundingEntry(reference: 'a', amountMinor: 1),
        PayrollCurrencyRoundingEntry(reference: 'b', amountMinor: 2),
      ];
      PayrollCurrencyRoundingResult? calculate() {
        return reconcilePayrollCurrencyRounding(
          sourceCurrency: 'USD',
          targetCurrency: 'LBP',
          rateNumerator: 5,
          rateDenominator: 3,
          entries: entries,
        );
      }

      final first = calculate();
      final second = calculate();

      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(first!.sourceTotalMinor, second!.sourceTotalMinor);
      expect(first.lineRoundedTotalMinor, second.lineRoundedTotalMinor);
      expect(first.aggregateRoundedMinor, second.aggregateRoundedMinor);
      expect(first.adjustmentMinor, second.adjustmentMinor);
      expect(
        first.entries.map((entry) => entry.targetAmountMinor).toList(),
        second.entries.map((entry) => entry.targetAmountMinor).toList(),
      );
      expect(
        () => first.entries.add(
          const PayrollCurrencyRoundedEntry(
            reference: 'later',
            sourceAmountMinor: 1,
            targetAmountMinor: 1,
          ),
        ),
        throwsA(isA<UnsupportedError>()),
      );
    });
  });
}
