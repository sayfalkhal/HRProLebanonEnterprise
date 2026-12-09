import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final calculator =
      File('lib/src/application/attendance_calculator.dart').readAsStringSync();
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();
  final calculationStart =
      calculator.indexOf('AttendanceDayResult calculateAttendanceDay(');
  final calculationEnd = calculator.lastIndexOf('\n}');
  expect(calculationStart, isNonNegative);
  expect(calculationEnd, greaterThan(calculationStart));
  final calculation =
      calculator.substring(calculationStart, calculationEnd + 2);

  // Model configuration: OWNER-CONFIRMED / RUNTIME UNVERIFIED (Luna 6 High).
  group('T038 attendance anomaly source invariants (NOT RUN)', () {
    test('passes persisted event IDs and timestamps into the calculator', () {
      expect(attendance, contains('final id = row[0] as String;'));
      expect(attendance, contains("'at': (row[1] as DateTime).toUtc(),"));
      expect(attendance, contains("'kind': row[2] as String,"));
      expect(
        attendance,
        contains("id: event['id'] as String,"),
      );
      expect(
        attendance,
        contains("at: event['at'] as DateTime,"),
      );
      expect(calculation, contains('duplicates.add(event.id)'));
      expect(calculation, contains('missing.add(event.id)'));
      expect(calculation, contains('invalid.add(event.id)'));
    });

    test('classifies missing, duplicate, invalid sequence, and incomplete breaks', () {
      expect(calculation, contains('final seen = <String>{};'));
      expect(calculation, contains('final key ='));
      expect(calculation, contains('if (!seen.add(key))'));
      expect(calculation, contains('case \'in\':'));
      expect(calculation, contains('case \'out\':'));
      expect(calculation, contains('case \'break_start\':'));
      expect(calculation, contains('case \'break_end\':'));
      expect(calculation, contains('if (segmentStart.isEmpty || openBreak)'));
      expect(calculation, contains('if (segmentStart.isNotEmpty || openBreak)'));
      expect(calculation, contains('if (!openBreak)'));
      expect(calculation, contains('if (segmentStart.isNotEmpty && openClockEvent != null)'));
      expect(calculation, contains('missing.add(openClockEvent)'));
      expect(calculation, contains('if (openBreak && openBreakEvent != null)'));
      expect(calculation, contains('missing.add(openBreakEvent)'));
      expect(calculation, contains("default:\n        invalid.add(event.id);"));
      expect(calculation, contains('missingEventIds: List.unmodifiable(missing)'));
      expect(calculation, contains('duplicateEventIds: List.unmodifiable(duplicates)'));
      expect(calculation, contains('invalidEventIds: List.unmodifiable(invalid)'));
    });

    test('counts only complete event-bounded work segments', () {
      final closeWork = _section(
        calculation,
        'void closeWork(DateTime end, String eventId) {',
        'for (final event in unique) {',
      );
      expect(closeWork, contains('if (end.isBefore(start))'));
      expect(closeWork, contains('invalid.add(eventId)'));
      expect(closeWork, contains('workedSeconds += end.difference(start).inSeconds;'));
      expect(closeWork, contains('workSegments.add((start, end));'));
      expect(calculation, contains("case 'out':"));
      expect(calculation, contains("case 'break_start':"));
      expect(calculation, contains("case 'break_end':"));
      expect(calculation, contains('workedMinutes: workedSeconds ~/ 60'));
    });

    test('uses actual DateTime instants across midnight', () {
      expect(calculation, contains('a.at.compareTo(b.at)'));
      expect(calculation, contains('event.at.difference(breakStart).inSeconds'));
      expect(calculation, contains('end.difference(start).inSeconds'));
      expect(attendance, contains("'at': (row[1] as DateTime).toUtc(),"));
      expect(attendance, contains("at: event['at'] as DateTime,"));
      expect(attendance, contains("scheduleFor(openShiftDay)?['ends_next_day'] == true"));
    });

    test('does not synthesize attendance events or worked minutes', () {
      expect(calculation, isNot(contains('AttendanceEvent(')));
      expect(calculation, isNot(contains('DateTime(')));
      expect(calculation, contains('workedSeconds += end.difference(start).inSeconds;'));
      expect(calculation, contains('workedMinutes: workedSeconds ~/ 60'));
      expect(calculation, isNot(contains('workedSeconds += 60')));
      expect(calculation, isNot(contains('workedMinutes: 1')));
    });
  });
}
