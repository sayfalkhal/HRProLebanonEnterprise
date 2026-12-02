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
}
