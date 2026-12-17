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
  final calculatorTest =
      File('test/attendance_calculator_test.dart').readAsStringSync();
  final anomalyTest =
      File('test/attendance_anomalies_source_test.dart').readAsStringSync();
  final calculationStart =
      calculator.indexOf('AttendanceDayResult calculateAttendanceDay(');
  final calculationEnd = calculator.lastIndexOf('\n}');
  expect(calculationStart, isNonNegative);
  expect(calculationEnd, greaterThan(calculationStart));
  final calculation =
      calculator.substring(calculationStart, calculationEnd + 2);

  // Model evidence: OWNER-CONFIRMED / RUNTIME UNVERIFIED.
  group('T042 attendance break integrity source invariants (NOT RUN)', () {
    test('keeps each clock and break transition separately classified', () {
      final transitions = _section(
        calculation,
        'switch (event.kind) {',
        'default:\n        invalid.add(event.id);',
      );
      expect(transitions, contains("case 'in':"));
      expect(transitions, contains("case 'out':"));
      expect(transitions, contains("case 'break_start':"));
      expect(transitions, contains("case 'break_end':"));
      expect(transitions, contains('if (segmentStart.isNotEmpty || openBreak)'));
      expect(transitions, contains('if (segmentStart.isEmpty || openBreak)'));
      expect(transitions, contains('if (!openBreak)'));
      expect(transitions, contains('invalid.add(event.id)'));
      expect(transitions, contains('missing.add(event.id)'));
      expect(transitions, contains('openBreak = true;'));
      expect(transitions, contains('openBreak = false;'));
    });

    test('classifies same-instant duplicate events deterministically', () {
      expect(calculation, contains('a.at.compareTo(b.at)'));
      expect(calculation, contains('a.id.compareTo(b.id)'));
      expect(calculation, contains('event.at.toUtc().microsecondsSinceEpoch'));
      expect(
        calculation,
        contains(r"final key = '${event.at.toUtc().microsecondsSinceEpoch}:${event.kind}'"),
      );
      expect(calculation, contains('if (!seen.add(key))'));
      expect(calculation, contains('duplicates.add(event.id)'));
      expect(calculation, contains('unique.add(event)'));
      expect(calculation, contains('for (final event in unique)'));
    });

    test('does not infer work for missing or unclosed event pairs', () {
      final closeWork = _section(
        calculation,
        'void closeWork(DateTime end, String eventId) {',
        'for (final event in unique) {',
      );
      expect(closeWork, contains('if (segmentStart case [final DateTime start])'));
      expect(closeWork, contains('workedSeconds += end.difference(start).inSeconds;'));
      expect(closeWork, contains('workedRemainderMicros +='));
      expect(closeWork, contains('end.difference(start).inMicroseconds %'));
      expect(calculation, contains('if (segmentStart.isNotEmpty && openClockEvent != null)'));
      expect(calculation, contains('missing.add(openClockEvent)'));
      expect(calculation, contains('if (openBreak && openBreakEvent != null)'));
      expect(calculation, contains('missing.add(openBreakEvent)'));
      expect(calculation, isNot(contains('AttendanceEvent(')));
      expect(calculation, isNot(contains('DateTime(')));
      expect(calculation, isNot(contains('workedSeconds += 60')));
      expect(calculation, isNot(contains('workedMinutes: 1')));
      expect(calculatorTest, contains("test('unmatched clock events do not create unverified worked time'"));
      expect(calculatorTest, contains("test('an unclosed break leaves its unobserved interval uncounted'"));
    });

    test('bounds paid and unpaid break totals by observed break events', () {
      final breakEnd = _section(
        calculation,
        "case 'break_end':",
        'default:\n        invalid.add(event.id);',
      );
      expect(breakEnd, contains('final breakStart = openBreakStartedAt;'));
      expect(breakEnd, contains('!event.at.isBefore(breakStart)'));
      expect(breakEnd, contains('event.at.difference(breakStart).inSeconds'));
      expect(breakEnd, contains('event.at.difference(breakStart).inMicroseconds %'));
      expect(breakEnd, contains('if (paidBreaks)'));
      expect(breakEnd, contains('paidBreakSeconds += duration;'));
      expect(breakEnd, contains('paidBreakRemainderMicros += remainderMicros;'));
      expect(breakEnd, contains('workedSeconds += duration;'));
      expect(breakEnd, contains('workedRemainderMicros += remainderMicros;'));
      expect(breakEnd, contains('workSegments.add((breakStart, event.at));'));
      expect(breakEnd, contains('unpaidBreakSeconds += duration;'));
      expect(breakEnd, contains('unpaidBreakRemainderMicros += remainderMicros;'));
      expect(breakEnd, contains('segmentStart = [event.at];'));
      expect(calculatorTest, contains("test('applies paid and unpaid break policy to worked minutes'"));
    });

    test('aggregates subsecond remainders before converting totals to minutes', () {
      expect(calculation, contains('var workedSeconds = 0;'));
      expect(calculation, contains('var workedRemainderMicros = 0;'));
      expect(calculation, contains('var paidBreakRemainderMicros = 0;'));
      expect(calculation, contains('var unpaidBreakRemainderMicros = 0;'));
      expect(calculation, contains('workedRemainderMicros +=\n'));
      expect(calculation, contains('inMicroseconds %\n'));
      expect(calculation, contains('_microsecondsPerSecond'));
      expect(calculation, contains('_microsecondsPerMinute'));
      expect(calculator, contains('const _microsecondsPerMinute = 60 * _microsecondsPerSecond;'));
      expect(calculation, contains('workedSeconds ~/ 60 +'));
      expect(calculation, contains('((workedSeconds % 60) * _microsecondsPerSecond +'));
      expect(calculation, contains('paidBreakRemainderMicros) ~/'));
      expect(calculation, contains('unpaidBreakRemainderMicros) ~/'));
      expect(calculation, isNot(contains('end.difference(start).inMinutes')));
      expect(calculatorTest, contains("test('aggregates confirmed fractional overtime segments before rounding'"));
    });

    test('aggregates overtime seconds and subsecond remainders before flooring', () {
      expect(calculation, contains('var beforeRemainderMicros = 0;'));
      expect(calculation, contains('var afterRemainderMicros = 0;'));
      expect(calculation, contains('beforeRemainderMicros +=\n'));
      expect(calculation, contains('afterRemainderMicros +=\n'));
      expect(calculation, contains('(beforeSeconds * _microsecondsPerSecond +'));
      expect(calculation, contains('beforeRemainderMicros) ~/\n        _microsecondsPerMinute'));
      expect(calculation, contains('(afterSeconds * _microsecondsPerSecond +'));
      expect(calculation, contains('afterRemainderMicros) ~/\n        _microsecondsPerMinute'));
    });

    test('unions overlapping night-window intersections before totaling', () {
      final night = _section(
        calculation,
        'for (final segment in workSegments) {\n    final overlaps',
        '  return AttendanceDayResult(',
      );
      expect(night, contains('for (final window in nightWindows)'));
      expect(night, contains('overlaps.add((start, end))'));
      expect(night, contains(r'overlaps.sort((a, b) => a.$1.compareTo(b.$1))'));
      expect(night, contains(r'!overlap.$1.isAfter(end)'));
      expect(night, contains(r'if (overlap.$2.isAfter(end)) end = overlap.$2;'));
      expect(night, contains('nightWorkSeconds += end.difference(start).inSeconds;'));
      expect(night, contains('nightWorkRemainderMicros +=\n'));
      expect(night, contains('end.difference(start).inMicroseconds %'));
      expect(calculation, contains('nightWorkMinutes:\n        (nightWorkSeconds * _microsecondsPerSecond +'));
      expect(calculation, contains('nightWorkRemainderMicros) ~/\n        _microsecondsPerMinute'));
      expect(calculatorTest, contains("test('unions overlapping night windows for an overnight scheduled shift'"));
    });

    test('orders explicit-offset instants by instant and preserves T038 checks', () {
      expect(calculatorTest, contains("DateTime.parse('2026-06-01T\$time:00+03:00')"));
      expect(calculatorTest, contains('2026-06-02T00:30:00+03:00'));
      expect(calculatorTest, contains("test('uses explicit offsets for Lebanon spring DST instants'"));
      expect(calculatorTest, contains("test('orders repeated Lebanon autumn wall times by explicit offset'"));
      expect(calculatorTest, contains('2025-03-29T23:45:00+02:00'));
      expect(calculatorTest, contains('2025-03-30T02:15:00+03:00'));
      expect(calculatorTest, contains('2025-10-25T23:15:00+03:00'));
      expect(calculatorTest, contains('2025-10-25T23:15:00+02:00'));
      expect(calculation, contains('final time = a.at.compareTo(b.at);'));
      expect(calculation, contains('event.at.toUtc().microsecondsSinceEpoch'));
      expect(
        anomalyTest,
        contains("expect(calculation, contains('final seen = <String>{};'))"),
      );
      expect(anomalyTest, contains("expect(calculation, contains('missing.add(openClockEvent)'))"));
      expect(anomalyTest, contains("expect(calculation, contains('workedSeconds += end.difference(start).inSeconds;'))"));
      expect(anomalyTest, contains("expect(calculation, isNot(contains('DateTime(')))"));
    });
  });
}
