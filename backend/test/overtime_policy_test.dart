import 'package:hrpro_backend/src/application/overtime_policy.dart';
import 'package:test/test.dart';

void main() {
  test('multiplies and sums overtime with exact decimal precision', () {
    expect(overtimeDecimal(30 * overtimeFactorBasisPoints('1.3333')), '39.999');
    expect(
      overtimeDecimal(
        30 * overtimeFactorBasisPoints('1.3333') +
            7 * overtimeFactorBasisPoints('1.025'),
      ),
      '47.174',
    );
    expect(overtimeDecimal(overtimeFactorBasisPoints(null)), '1');
  });

  test('normalizes equivalent settings and rejects invalid factors', () {
    expect(
      normalizeOvertimeFactors({
        'weekly_rest': '2.000',
        'workday': '1.0000',
        'company_holiday': '1.5000',
      }),
      {'weekly_rest': '2', 'company_holiday': '1.5'},
    );
    for (final value in ['0', '1.11111', '1e2', '-1.5', 1.5]) {
      expect(() => overtimeFactorBasisPoints(value), throwsFormatException);
    }
    expect(
      () => normalizeOvertimeFactors({'lebanese_holiday': '2'}),
      throwsFormatException,
    );
  });
}
