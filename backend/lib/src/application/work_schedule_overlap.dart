import 'work_schedule_on_date.dart';

typedef ShiftOverlap = ({int start, int end});

const scheduleDay = Duration(days: 1);
final firstScheduleDate = DateTime.utc(1);
final lastScheduleDate = DateTime.utc(9999, 12, 31);

String scheduleDateKey(DateTime day) => day.toIso8601String().substring(0, 10);

/// Intersections on the later civil date, represented by local clock minutes.
List<ShiftOverlap> overnightShiftOverlaps(
  Map<String, dynamic>? earlier,
  Map<String, dynamic>? later, {
  required int earlierWeekday,
  Map<String, dynamic>? earlierHoliday,
  Map<String, dynamic>? laterHoliday,
}) {
  final shifts = _workingBlocks(earlier, earlierWeekday, earlierHoliday);
  final overnightEnds = [
    for (final shift in shifts)
      if (shift['end_time'] case final String end
          when shift['ends_next_day'] == true)
        _clockMinute(end),
  ];
  if (overnightEnds.isEmpty) return const [];

  final latestEnd = overnightEnds.reduce((a, b) => a > b ? a : b);
  final nextWeekday = earlierWeekday == DateTime.sunday
      ? DateTime.monday
      : earlierWeekday + 1;
  final overlaps = <ShiftOverlap>[];
  for (final shift in _workingBlocks(later, nextWeekday, laterHoliday)) {
    final startTime = shift['start_time'];
    final endTime = shift['end_time'];
    if (startTime is! String || endTime is! String) continue;
    final start = _clockMinute(startTime);
    final end = shift['ends_next_day'] == true ? 1440 : _clockMinute(endTime);
    final overlapEnd = end < latestEnd ? end : latestEnd;
    if (start < overlapEnd) overlaps.add((start: start, end: overlapEnd));
  }
  return overlaps;
}

ShiftOverlap? introducedShiftOverlap(
  List<ShiftOverlap> previous,
  List<ShiftOverlap> proposed,
) => proposed
    .where(
      (candidate) => !previous.any(
        (existing) =>
            existing.start <= candidate.start && existing.end >= candidate.end,
      ),
    )
    .firstOrNull;

List<Map> _workingBlocks(
  Map<String, dynamic>? schedule,
  int weekday,
  Map<String, dynamic>? holiday,
) {
  holiday = applicableHolidayOnDate(holiday);
  if (!isScheduledWorkday(schedule, weekday) ||
      (holiday != null && !holidayRequiresWork(schedule, holiday))) {
    return const [];
  }
  final blocks = schedule!['segments'];
  return blocks is List && blocks.isNotEmpty ? blocks.cast<Map>() : [schedule];
}

int _clockMinute(String value) =>
    int.parse(value.substring(0, 2)) * 60 + int.parse(value.substring(3, 5));

String shiftClockTime(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

/// The earlier date of every pair affected by a one-day revision.
List<DateTime> oneDayOverlapChecks(DateTime date) => [
  if (date.isAfter(firstScheduleDate)) date.subtract(scheduleDay),
  if (date.isBefore(lastScheduleDate)) date,
];

/// The earlier date of each distinct pair affected by a recurring revision.
///
/// Holidays and overrides are finite exceptions. Away from those dates, the
/// old and new patterns repeat together after a common rotation period.
List<DateTime> recurringOverlapChecks({
  required DateTime from,
  required DateTime? nextRevision,
  required Iterable<DateTime> specialDates,
  required int oldWeeks,
  required int newWeeks,
}) {
  final firstPair = from.isAfter(firstScheduleDate)
      ? from.subtract(scheduleDay)
      : from;
  final lastPair = (nextRevision ?? lastScheduleDate).subtract(scheduleDay);
  if (lastPair.isBefore(firstPair)) return const [];
  final boundaryPairs = {
    if (from.isAfter(firstScheduleDate)) firstPair,
    if (nextRevision != null) lastPair,
  };
  for (final special in specialDates) {
    for (final pair in oneDayOverlapChecks(special)) {
      if (!pair.isBefore(firstPair) && !pair.isAfter(lastPair)) {
        boundaryPairs.add(pair);
      }
    }
  }
  var a = oldWeeks;
  var b = newWeeks;
  while (b != 0) {
    final remainder = a % b;
    a = b;
    b = remainder;
  }
  final cycleDays = 7 * oldWeeks * newWeeks ~/ a;
  final ordinaryLast = nextRevision == null
      ? lastPair
      : lastPair.subtract(scheduleDay);
  final checks = {...boundaryPairs};
  for (var offset = 0; offset < cycleDays; offset++) {
    var day = from.add(Duration(days: offset));
    while (!day.isAfter(ordinaryLast) && boundaryPairs.contains(day)) {
      day = day.add(Duration(days: cycleDays));
    }
    if (!day.isAfter(ordinaryLast)) checks.add(day);
  }
  return checks.toList()..sort();
}
