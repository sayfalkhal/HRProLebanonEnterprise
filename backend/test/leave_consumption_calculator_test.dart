import 'package:hrpro_backend/src/application/leave_consumption_calculator.dart';
import 'package:test/test.dart';

LeaveConsumptionResult calculate(
  Iterable<LeaveConsumptionDayFact> facts, {
  required String start,
  required String end,
  required String unit,
  bool consumesBalance = true,
}) =>
    calculateLeaveConsumption(
      facts,
      LeaveConsumptionPolicy(
        unitCode: unit,
        consumesBalance: consumesBalance,
      ),
      requestStartDate: start,
      requestEndDate: end,
    );

LeaveConsumptionDayFact fact(String date, int quantity, String unit) =>
    LeaveConsumptionDayFact(
      date: date,
      quantityMicros: quantity,
      unitCode: unit,
    );

void main() {
  group('calculateLeaveConsumption', () {
    test('sums explicit daily quantities exactly for a complete request period', () {
      final result = calculate(
        [
          fact('2026-12-08', 1, 'hours'),
          fact('2026-12-09', 1234567, 'hours'),
          fact('2026-12-10', 999999, 'hours'),
        ],
        start: '2026-12-08',
        end: '2026-12-10',
        unit: 'hours',
      );

      expect(result.quantityMicros, BigInt.from(2234567));
      expect(result.unitCode, 'hours');
    });

    test('aggregates near signed 64-bit input limits with BigInt', () {
      const maxSignedInt = 0x7fffffffffffffff;
      final result = calculate(
        [
          fact('2026-12-08', maxSignedInt, 'hours'),
          fact('2026-12-09', maxSignedInt, 'hours'),
        ],
        start: '2026-12-08',
        end: '2026-12-09',
        unit: 'hours',
      );

      expect(
        result.quantityMicros,
        BigInt.from(maxSignedInt) * BigInt.from(2),
      );
      expect(result.unitCode, 'hours');
    });

    test('uses supplied daily facts without inferring weekdays or holidays', () {
      final result = calculate(
        [
          fact('2026-12-06', 500000, 'days'),
          fact('2026-12-07', 250000, 'days'),
        ],
        start: '2026-12-06',
        end: '2026-12-07',
        unit: 'days',
      );

      expect(result.quantityMicros, BigInt.from(750000));
      expect(result.unitCode, 'days');
    });

    test('returns zero for a non-consuming policy after validating complete facts', () {
      final result = calculate(
        [
          fact('2026-12-08', 2000000, 'hours'),
          fact('2026-12-09', 0, 'hours'),
        ],
        start: '2026-12-08',
        end: '2026-12-09',
        unit: 'hours',
        consumesBalance: false,
      );

      expect(result.quantityMicros, BigInt.zero);
      expect(result.unitCode, 'hours');

      expect(
        () => calculate(
          [fact('2026-12-08', -1, 'hours')],
          start: '2026-12-08',
          end: '2026-12-08',
          unit: 'hours',
          consumesBalance: false,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('accepts both supported balance units', () {
      for (final unit in ['days', 'hours']) {
        final result = calculate(
          [fact('2026-12-08', 1, unit)],
          start: '2026-12-08',
          end: '2026-12-08',
          unit: unit,
        );
        expect(result.quantityMicros, BigInt.one);
        expect(result.unitCode, unit);
      }
    });

    test('rejects an empty set of daily facts for a nonempty period', () {
      expect(
        () => calculate(
          const <LeaveConsumptionDayFact>[],
          start: '2026-12-08',
          end: '2026-12-08',
          unit: 'hours',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects an omitted first request day', () {
      expect(
        () => calculate(
          [
            fact('2026-12-09', 1, 'hours'),
            fact('2026-12-10', 1, 'hours'),
          ],
          start: '2026-12-08',
          end: '2026-12-10',
          unit: 'hours',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects an omitted middle request day', () {
      expect(
        () => calculate(
          [
            fact('2026-12-08', 1, 'hours'),
            fact('2026-12-10', 1, 'hours'),
          ],
          start: '2026-12-08',
          end: '2026-12-10',
          unit: 'hours',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects an omitted last request day', () {
      expect(
        () => calculate(
          [
            fact('2026-12-08', 1, 'hours'),
            fact('2026-12-09', 1, 'hours'),
          ],
          start: '2026-12-08',
          end: '2026-12-10',
          unit: 'hours',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects a daily fact outside the request period', () {
      expect(
        () => calculate(
          [
            fact('2026-12-08', 1, 'hours'),
            fact('2026-12-09', 1, 'hours'),
            fact('2026-12-10', 1, 'hours'),
          ],
          start: '2026-12-08',
          end: '2026-12-09',
          unit: 'hours',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects duplicate day keys', () {
      expect(
        () => calculate(
          [
            fact('2026-12-08', 1000000, 'hours'),
            fact('2026-12-08', 1000000, 'hours'),
          ],
          start: '2026-12-08',
          end: '2026-12-08',
          unit: 'hours',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects malformed daily facts and request period dates', () {
      for (final date in ['2026-2-08', '2026-02-30', 'not-a-date']) {
        expect(
          () => calculate(
            [fact(date, 1, 'hours')],
            start: '2026-12-08',
            end: '2026-12-08',
            unit: 'hours',
          ),
          throwsA(isA<ArgumentError>()),
          reason: 'daily fact date $date must be rejected',
        );
      }

      for (final dates in [
        ('2026-2-08', '2026-12-08'),
        ('2026-02-30', '2026-03-01'),
        ('2026-12-09', '2026-12-08'),
      ]) {
        expect(
          () => calculate(
            [fact('2026-12-08', 1, 'hours')],
            start: dates.$1,
            end: dates.$2,
            unit: 'hours',
          ),
          throwsA(isA<ArgumentError>()),
          reason: 'request period ${dates.$1}..${dates.$2} must be rejected',
        );
      }
    });

    test('accepts canonical early dates and rejects a non-leap century date', () {
      final firstYear = calculate(
        [fact('0001-01-01', 1, 'days')],
        start: '0001-01-01',
        end: '0001-01-01',
        unit: 'days',
      );
      expect(firstYear.quantityMicros, BigInt.one);

      expect(
        () => calculate(
          [fact('0099-02-29', 1, 'days')],
          start: '0099-02-29',
          end: '0099-02-29',
          unit: 'days',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects unsupported policy and fact units', () {
      expect(
        () => calculate(
          [fact('2026-12-08', 1, 'minutes')],
          start: '2026-12-08',
          end: '2026-12-08',
          unit: 'minutes',
        ),
        throwsA(isA<ArgumentError>()),
      );

      expect(
        () => calculate(
          [fact('2026-12-08', 1, 'minutes')],
          start: '2026-12-08',
          end: '2026-12-08',
          unit: 'hours',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects conflicting policy and daily fact units', () {
      expect(
        () => calculate(
          [fact('2026-12-08', 1000000, 'days')],
          start: '2026-12-08',
          end: '2026-12-08',
          unit: 'hours',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects blank or noncanonical unit codes', () {
      for (final unit in ['', ' hours']) {
        expect(
          () => calculate(
            [fact('2026-12-08', 1, unit)],
            start: '2026-12-08',
            end: '2026-12-08',
            unit: unit,
          ),
          throwsA(isA<ArgumentError>()),
          reason: 'unit code "$unit" must be rejected',
        );
      }
    });

    test('rejects negative daily quantities', () {
      expect(
        () => calculate(
          [fact('2026-12-08', -1, 'hours')],
          start: '2026-12-08',
          end: '2026-12-08',
          unit: 'hours',
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
