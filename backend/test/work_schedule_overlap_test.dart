import 'package:hrpro_backend/src/application/work_schedule_on_date.dart';
import 'package:hrpro_backend/src/application/work_schedule_overlap.dart';
import 'package:test/test.dart';

void main() {
  const overnight = {
    'weekdays': [7],
    'start_time': '22:00',
    'end_time': '10:00',
    'ends_next_day': true,
  };
  const monday = {
    'weekdays': [1],
    'segments': [
      {'start_time': '08:00', 'end_time': '08:30'},
      {'start_time': '09:00', 'end_time': '12:00'},
    ],
  };

  test('reports only the covered portions of split shifts', () {
    final overlaps = overnightShiftOverlaps(
      overnight,
      monday,
      earlierWeekday: 7,
    );
    expect(overlaps, [(start: 480, end: 510), (start: 540, end: 600)]);
    final adjacent = {
      ...monday,
      'segments': [
        {'start_time': '10:00', 'end_time': '12:00'},
      ],
    };
    expect(
      overnightShiftOverlaps(overnight, adjacent, earlierWeekday: 7),
      isEmpty,
    );
  });

  test('honors holiday rest and explicit holiday work', () {
    const holiday = {'work_required': false};
    expect(
      overnightShiftOverlaps(
        overnight,
        monday,
        earlierWeekday: 7,
        laterHoliday: holiday,
      ),
      isEmpty,
    );
    expect(
      overnightShiftOverlaps(
        overnight,
        {...monday, 'override_kind': 'work'},
        earlierWeekday: 7,
        laterHoliday: holiday,
      ),
      hasLength(2),
    );
  });

  test('schedule conflicts use only resolved holiday applicability', () {
    expect(
      overnightShiftOverlaps(
        overnight,
        monday,
        earlierWeekday: 7,
        laterHoliday: {
          'public_reference': {
            'applicability_status': 'review_required',
            'work_required': false,
          },
        },
      ),
      hasLength(2),
      reason: 'An unresolved reference must not suppress scheduled work.',
    );
    expect(
      overnightShiftOverlaps(
        overnight,
        monday,
        earlierWeekday: 7,
        laterHoliday: {
          'public_reference': {
            'applicability_status': 'applicable',
            'work_required': false,
          },
        },
      ),
      isEmpty,
      reason: 'A resolved rest holiday suppresses the later shift.',
    );
  });

  test('one-day work override preserves holiday applicability resolution', () {
    const excludedHoliday = {
      'public_reference': {
        'applicability_status': 'not_applicable',
        'work_required': false,
      },
    };
    final oneDayWork = {...monday, 'override_kind': 'work'};
    expect(applicableHolidayOnDate(excludedHoliday), isNull);
    expect(holidayRequiresWork(oneDayWork, excludedHoliday), isFalse);
    expect(
      overnightShiftOverlaps(
        overnight,
        oneDayWork,
        earlierWeekday: 7,
        laterHoliday: excludedHoliday,
      ),
      hasLength(2),
    );

    const applicableRestHoliday = {
      'public_reference': {
        'applicability_status': 'applicable',
        'work_required': false,
      },
    };
    expect(applicableHolidayOnDate(applicableRestHoliday), {
      'applicability_status': 'applicable',
      'work_required': false,
    });
    expect(holidayRequiresWork(oneDayWork, applicableRestHoliday), isTrue);
    expect(
      overnightShiftOverlaps(
        overnight,
        oneDayWork,
        earlierWeekday: 7,
        laterHoliday: applicableRestHoliday,
      ),
      hasLength(2),
    );
  });

  test('accepts a reduced old conflict and rejects newly covered minutes', () {
    expect(
      introducedShiftOverlap(
        [(start: 480, end: 600)],
        [(start: 480, end: 540)],
      ),
      isNull,
    );
    expect(
      introducedShiftOverlap(
        [(start: 500, end: 600)],
        [(start: 480, end: 550)],
      ),
      (start: 480, end: 550),
    );
  });

  test(
    'checks representative recurring dates and distant dated exceptions',
    () {
      final monday = DateTime.utc(2028, 1, 10);
      final nextMonday = monday.add(const Duration(days: 7));
      final farDate = DateTime.utc(2030, 5, 20);
      final dates = recurringOverlapChecks(
        from: monday,
        nextRevision: null,
        specialDates: [monday, farDate],
        oldWeeks: 1,
        newWeeks: 1,
      );
      expect(
        dates,
        containsAll([
          monday.subtract(scheduleDay),
          monday,
          nextMonday,
          farDate.subtract(scheduleDay),
          farDate,
        ]),
      );
      final next = monday.add(const Duration(days: 14));
      expect(
        recurringOverlapChecks(
          from: monday,
          nextRevision: next,
          specialDates: [farDate],
          oldWeeks: 7,
          newWeeks: 8,
        ).last,
        next.subtract(scheduleDay),
      );
    },
  );
}
