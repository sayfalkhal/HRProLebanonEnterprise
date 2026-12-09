import 'package:hrpro_backend/src/application/attendance_calculator.dart';
import 'package:test/test.dart';

void main() {
  DateTime at(String time) => DateTime.parse('2026-06-01T$time:00+03:00');

  test('rounds daily work totals with explicit modes', () {
    expect(roundWorkedMinutes(487, 15, 'nearest'), 480);
    expect(roundWorkedMinutes(488, 15, 'nearest'), 495);
    expect(roundWorkedMinutes(125, 10, 'nearest'), 130);
    expect(roundWorkedMinutes(487, 15, 'down'), 480);
    expect(roundWorkedMinutes(481, 15, 'up'), 495);
    expect(roundWorkedMinutes(487, 0, 'nearest'), 487);
  });

  test('minimum overtime threshold qualifies the full daily candidate', () {
    expect(applyOvertimeMinimum(7, 30), 0);
    expect(applyOvertimeMinimum(30, 30), 30);
    expect(applyOvertimeMinimum(40, 30), 40);
    expect(applyOvertimeMinimum(7, 0), 7);
  });

  test('counts split work around an unpaid break and schedule variances', () {
    final result = calculateAttendanceDay(
      [
        AttendanceEvent(id: 'in', at: at('08:50'), kind: 'in'),
        AttendanceEvent(id: 'break-out', at: at('12:00'), kind: 'break_start'),
        AttendanceEvent(id: 'break-in', at: at('12:30'), kind: 'break_end'),
        AttendanceEvent(id: 'out', at: at('17:30'), kind: 'out'),
      ],
      schedule: AttendanceSchedule(
        startsAt: at('09:00'),
        endsAt: at('17:00'),
        graceMinutes: 5,
        beforeShiftGraceMinutes: 5,
        afterShiftGraceMinutes: 15,
      ),
    );

    expect(result.workedMinutes, 490);
    expect(result.lateMinutes, 0);
    expect(result.leftEarlyMinutes, 0);
    expect(result.overtimeBeforeMinutes, 10);
    expect(result.overtimeAfterMinutes, 30);
    expect(result.reviewableOvertimeBeforeMinutes, 5);
    expect(result.reviewableOvertimeAfterMinutes, 15);
    expect(result.missingEventIds, isEmpty);
    expect(result.duplicateEventIds, isEmpty);
    expect(result.firstIn, at('08:50'));
    expect(result.lastOut, at('17:30'));
  });

  test(
    'flags duplicate, unmatched, and unknown events without losing originals',
    () {
      final result = calculateAttendanceDay([
        AttendanceEvent(id: 'in-1', at: at('09:00'), kind: 'in'),
        AttendanceEvent(id: 'in-duplicate', at: at('09:00'), kind: 'in'),
        AttendanceEvent(id: 'unknown', at: at('10:00'), kind: 'pulse'),
      ]);

      expect(result.workedMinutes, 0);
      expect(result.duplicateEventIds, ['in-duplicate']);
      expect(result.invalidEventIds, ['unknown']);
      expect(result.missingEventIds, ['in-1']);
    },
  );

  test(
    'calculates lateness, early departure, and overnight-safe intervals',
    () {
      final result = calculateAttendanceDay(
        [
          AttendanceEvent(id: 'in', at: at('09:20'), kind: 'in'),
          AttendanceEvent(id: 'out', at: at('16:30'), kind: 'out'),
        ],
        schedule: AttendanceSchedule(
          startsAt: at('09:00'),
          endsAt: at('17:00'),
        ),
      );

      expect(result.workedMinutes, 430);
      expect(result.lateMinutes, 20);
      expect(result.leftEarlyMinutes, 30);
      expect(result.overtimeBeforeMinutes, 0);
      expect(result.overtimeAfterMinutes, 0);
    },
  );

  test('applies paid and unpaid break policy to worked minutes', () {
    final events = [
      AttendanceEvent(id: 'in', at: at('09:00'), kind: 'in'),
      AttendanceEvent(id: 'break-out', at: at('12:00'), kind: 'break_start'),
      AttendanceEvent(id: 'break-in', at: at('13:00'), kind: 'break_end'),
      AttendanceEvent(id: 'out', at: at('17:00'), kind: 'out'),
    ];
    final paid = calculateAttendanceDay(events, paidBreaks: true);
    final unpaid = calculateAttendanceDay(events);

    expect(paid.workedMinutes, 480);
    expect(paid.paidBreakMinutes, 60);
    expect(paid.unpaidBreakMinutes, 0);
    expect(unpaid.workedMinutes, 420);
    expect(unpaid.paidBreakMinutes, 0);
    expect(unpaid.unpaidBreakMinutes, 60);
  });

  test('counts configured night work across midnight and paid breaks', () {
    final events = [
      AttendanceEvent(id: 'in', at: at('21:00'), kind: 'in'),
      AttendanceEvent(id: 'break-out', at: at('23:00'), kind: 'break_start'),
      AttendanceEvent(
        id: 'break-in',
        at: DateTime.parse('2026-06-02T00:30:00+03:00'),
        kind: 'break_end',
      ),
      AttendanceEvent(
        id: 'out',
        at: DateTime.parse('2026-06-02T02:00:00+03:00'),
        kind: 'out',
      ),
    ];
    final window = (at('22:00'), DateTime.parse('2026-06-02T06:00:00+03:00'));

    final unpaid = calculateAttendanceDay(events, nightWindows: [window]);
    final paid = calculateAttendanceDay(
      events,
      paidBreaks: true,
      nightWindows: [window],
    );

    expect(unpaid.workedMinutes, 210);
    expect(unpaid.nightWorkMinutes, 150);
    expect(paid.workedMinutes, 300);
    expect(paid.nightWorkMinutes, 240);
  });

  test('unmatched clock events do not create unverified worked time', () {
    final unmatchedOut = calculateAttendanceDay([
      AttendanceEvent(id: 'orphan-out', at: at('08:00'), kind: 'out'),
    ]);
    final danglingIn = calculateAttendanceDay([
      AttendanceEvent(id: 'open-in', at: at('09:00'), kind: 'in'),
    ]);

    expect(unmatchedOut.workedMinutes, 0);
    expect(unmatchedOut.missingEventIds, ['orphan-out']);
    expect(unmatchedOut.firstIn, isNull);
    expect(unmatchedOut.lastOut, isNull);
    expect(danglingIn.workedMinutes, 0);
    expect(danglingIn.missingEventIds, ['open-in']);
    expect(danglingIn.firstIn, at('09:00'));
    expect(danglingIn.lastOut, isNull);
  });

  test('classifies conflicting clock and break transitions by event ID', () {
    final result = calculateAttendanceDay([
      AttendanceEvent(id: 'shift-in', at: at('09:00'), kind: 'in'),
      AttendanceEvent(id: 'stray-break-end', at: at('09:30'), kind: 'break_end'),
      AttendanceEvent(id: 'shift-out', at: at('10:00'), kind: 'out'),
      AttendanceEvent(id: 'second-out', at: at('10:30'), kind: 'out'),
      AttendanceEvent(id: 'second-in', at: at('11:00'), kind: 'in'),
      AttendanceEvent(id: 'break-start', at: at('12:00'), kind: 'break_start'),
      AttendanceEvent(id: 'in-during-break', at: at('12:15'), kind: 'in'),
      AttendanceEvent(id: 'break-end', at: at('12:30'), kind: 'break_end'),
      AttendanceEvent(id: 'final-out', at: at('13:00'), kind: 'out'),
    ]);

    expect(result.workedMinutes, 150);
    expect(result.missingEventIds, ['second-out']);
    expect(result.invalidEventIds, ['stray-break-end', 'in-during-break']);
    expect(result.firstIn, at('09:00'));
    expect(result.lastOut, at('13:00'));
  });

  test('an unclosed break leaves its unobserved interval uncounted', () {
    final result = calculateAttendanceDay(
      [
        AttendanceEvent(id: 'in', at: at('09:00'), kind: 'in'),
        AttendanceEvent(id: 'break-start', at: at('12:00'), kind: 'break_start'),
      ],
      paidBreaks: true,
    );

    expect(result.workedMinutes, 180);
    expect(result.paidBreakMinutes, 0);
    expect(result.unpaidBreakMinutes, 0);
    expect(result.missingEventIds, ['break-start']);
  });

  test('unions overlapping night windows for an overnight scheduled shift', () {
    final nextDay(String time) => DateTime.parse('2026-06-02T$time:00+03:00');
    final result = calculateAttendanceDay(
      [
        AttendanceEvent(id: 'in', at: at('21:30'), kind: 'in'),
        AttendanceEvent(id: 'out', at: nextDay('05:00'), kind: 'out'),
      ],
      schedule: AttendanceSchedule(
        startsAt: at('21:30'),
        endsAt: nextDay('03:00'),
      ),
      nightWindows: [
        (at('22:00'), nextDay('02:00')),
        (nextDay('00:00'), nextDay('04:00')),
      ],
    );

    expect(result.workedMinutes, 450);
    expect(result.nightWorkMinutes, 360);
    expect(result.overtimeBeforeMinutes, 0);
    expect(result.overtimeAfterMinutes, 120);
    expect(result.firstIn, at('21:30'));
    expect(result.lastOut, nextDay('05:00'));
  });

  test('aggregates confirmed fractional overtime segments before rounding', () {
    final result = calculateAttendanceDay(
      [
        AttendanceEvent(
          id: 'in',
          at: DateTime.parse('2026-06-01T08:57:00+03:00'),
          kind: 'in',
        ),
        AttendanceEvent(
          id: 'break-start-1',
          at: DateTime.parse('2026-06-01T08:57:40+03:00'),
          kind: 'break_start',
        ),
        AttendanceEvent(
          id: 'break-end-1',
          at: DateTime.parse('2026-06-01T08:58:20+03:00'),
          kind: 'break_end',
        ),
        AttendanceEvent(
          id: 'break-start-2',
          at: DateTime.parse('2026-06-01T08:59:00+03:00'),
          kind: 'break_start',
        ),
        AttendanceEvent(
          id: 'break-end-2',
          at: DateTime.parse('2026-06-01T09:00:00+03:00'),
          kind: 'break_end',
        ),
        AttendanceEvent(
          id: 'break-start-3',
          at: DateTime.parse('2026-06-01T09:00:40+03:00'),
          kind: 'break_start',
        ),
        AttendanceEvent(
          id: 'break-end-3',
          at: DateTime.parse('2026-06-01T09:01:00+03:00'),
          kind: 'break_end',
        ),
        AttendanceEvent(
          id: 'out',
          at: DateTime.parse('2026-06-01T09:01:40+03:00'),
          kind: 'out',
        ),
      ],
      schedule: AttendanceSchedule(
        startsAt: at('09:00'),
        endsAt: at('09:00'),
      ),
    );

    expect(result.overtimeBeforeMinutes, 1);
    expect(result.overtimeAfterMinutes, 1);
    expect(result.reviewableOvertimeBeforeMinutes, 1);
    expect(result.reviewableOvertimeAfterMinutes, 1);
  });
}
