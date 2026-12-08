import 'package:hrpro_backend/src/application/leave_consumption_calculator.dart';
import 'package:test/test.dart';

void main() {
  group('calculateLeaveConsumption', () {
    test('sums explicit daily quantities without losing micro-units', () {
      final result = calculateLeaveConsumption(
        [
          LeaveConsumptionDayFact(
            date: '2026-12-08',
            quantityMicros: 1,
            unitCode: 'hour',
          ),
          LeaveConsumptionDayFact(
            date: '2026-12-09',
            quantityMicros: 1234567,
            unitCode: 'hour',
          ),
          LeaveConsumptionDayFact(
            date: '2026-12-10',
            quantityMicros: 999999,
            unitCode: 'hour',
          ),
        ],
        LeaveConsumptionPolicy(unitCode: 'hour', consumesBalance: true),
      );

      expect(result.quantityMicros, BigInt.from(2234567));
      expect(result.unitCode, 'hour');
    });

    test('aggregates near signed 64-bit input limits with BigInt', () {
      const maxSignedInt = 0x7fffffffffffffff;
      final result = calculateLeaveConsumption(
        [
          LeaveConsumptionDayFact(
            date: '2026-12-08',
            quantityMicros: maxSignedInt,
            unitCode: 'minute',
          ),
          LeaveConsumptionDayFact(
            date: '2026-12-09',
            quantityMicros: maxSignedInt,
            unitCode: 'minute',
          ),
        ],
        LeaveConsumptionPolicy(unitCode: 'minute', consumesBalance: true),
      );

      expect(
        result.quantityMicros,
        BigInt.from(maxSignedInt) * BigInt.from(2),
      );
      expect(result.unitCode, 'minute');
    });

    test('uses supplied daily facts without inferring weekdays or holidays', () {
      final result = calculateLeaveConsumption(
        [
          LeaveConsumptionDayFact(
            date: '2026-12-06',
            quantityMicros: 500000,
            unitCode: 'day',
          ),
          LeaveConsumptionDayFact(
            date: '2026-12-07',
            quantityMicros: 250000,
            unitCode: 'day',
          ),
        ],
        LeaveConsumptionPolicy(unitCode: 'day', consumesBalance: true),
      );

      expect(result.quantityMicros, BigInt.from(750000));
      expect(result.unitCode, 'day');
    });

    test('returns zero for a non-consuming policy after validating facts', () {
      final result = calculateLeaveConsumption(
        [
          LeaveConsumptionDayFact(
            date: '2026-12-08',
            quantityMicros: 2000000,
            unitCode: 'hour',
          ),
        ],
        LeaveConsumptionPolicy(unitCode: 'hour', consumesBalance: false),
      );

      expect(result.quantityMicros, BigInt.zero);
      expect(result.unitCode, 'hour');

      expect(
        () => calculateLeaveConsumption(
          [
            LeaveConsumptionDayFact(
              date: '2026-12-08',
              quantityMicros: -1,
              unitCode: 'hour',
            ),
          ],
          LeaveConsumptionPolicy(unitCode: 'hour', consumesBalance: false),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects an empty set of daily facts', () {
      expect(
        () => calculateLeaveConsumption(
          const <LeaveConsumptionDayFact>[],
          LeaveConsumptionPolicy(unitCode: 'hour', consumesBalance: true),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects malformed and noncanonical calendar dates', () {
      for (final date in ['2026-2-08', '2026-02-30', 'not-a-date']) {
        expect(
          () => calculateLeaveConsumption(
            [
              LeaveConsumptionDayFact(
                date: date,
                quantityMicros: 1,
                unitCode: 'hour',
              ),
            ],
            LeaveConsumptionPolicy(unitCode: 'hour', consumesBalance: true),
          ),
          throwsA(isA<ArgumentError>()),
          reason: 'date $date must be rejected',
        );
      }
    });

    test('accepts canonical early years and rejects a non-leap century date', () {
      final result = calculateLeaveConsumption(
        [
          LeaveConsumptionDayFact(
            date: '0001-01-01',
            quantityMicros: 1,
            unitCode: 'day',
          ),
          LeaveConsumptionDayFact(
            date: '0099-12-31',
            quantityMicros: 2,
            unitCode: 'day',
          ),
        ],
        LeaveConsumptionPolicy(unitCode: 'day', consumesBalance: true),
      );
      expect(result.quantityMicros, BigInt.from(3));

      expect(
        () => calculateLeaveConsumption(
          [
            LeaveConsumptionDayFact(
              date: '0099-02-29',
              quantityMicros: 1,
              unitCode: 'day',
            ),
          ],
          LeaveConsumptionPolicy(unitCode: 'day', consumesBalance: true),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects duplicate day keys', () {
      expect(
        () => calculateLeaveConsumption(
          [
            LeaveConsumptionDayFact(
              date: '2026-12-08',
              quantityMicros: 1000000,
              unitCode: 'hour',
            ),
            LeaveConsumptionDayFact(
              date: '2026-12-08',
              quantityMicros: 1000000,
              unitCode: 'hour',
            ),
          ],
          LeaveConsumptionPolicy(unitCode: 'hour', consumesBalance: true),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects conflicting policy and daily fact units', () {
      expect(
        () => calculateLeaveConsumption(
          [
            LeaveConsumptionDayFact(
              date: '2026-12-08',
              quantityMicros: 1000000,
              unitCode: 'day',
            ),
          ],
          LeaveConsumptionPolicy(unitCode: 'hour', consumesBalance: true),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects blank or noncanonical unit codes', () {
      for (final unitCode in ['', ' hour']) {
        expect(
          () => calculateLeaveConsumption(
            [
              LeaveConsumptionDayFact(
                date: '2026-12-08',
                quantityMicros: 1,
                unitCode: unitCode,
              ),
            ],
            LeaveConsumptionPolicy(
              unitCode: unitCode,
              consumesBalance: true,
            ),
          ),
          throwsA(isA<ArgumentError>()),
          reason: 'unit code "$unitCode" must be rejected',
        );
      }
    });

    test('rejects negative daily quantities', () {
      expect(
        () => calculateLeaveConsumption(
          [
            LeaveConsumptionDayFact(
              date: '2026-12-08',
              quantityMicros: -1,
              unitCode: 'hour',
            ),
          ],
          LeaveConsumptionPolicy(unitCode: 'hour', consumesBalance: true),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
