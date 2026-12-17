/// Deterministic attendance arithmetic. All timestamps must be parsed with an
/// explicit UTC offset before they reach this calculation.
const _microsecondsPerSecond =
    Duration.microsecondsPerMillisecond * Duration.millisecondsPerSecond;
const _microsecondsPerMinute = 60 * _microsecondsPerSecond;

final class AttendanceEvent {
  const AttendanceEvent({
    required this.id,
    required this.at,
    required this.kind,
  });

  final String id;
  final DateTime at;
  final String kind;
}

final class AttendanceSchedule {
  const AttendanceSchedule({
    required this.startsAt,
    required this.endsAt,
    this.graceMinutes = 0,
    this.beforeShiftGraceMinutes = 0,
    this.afterShiftGraceMinutes = 0,
  });

  final DateTime startsAt;
  final DateTime endsAt;
  final int graceMinutes;
  final int beforeShiftGraceMinutes;
  final int afterShiftGraceMinutes;
}

int roundWorkedMinutes(int minutes, int intervalMinutes, String mode) {
  if (intervalMinutes == 0) return minutes;
  if (intervalMinutes < 1 || !{'nearest', 'down', 'up'}.contains(mode)) {
    throw ArgumentError('Invalid work rounding policy');
  }
  final lower = minutes - minutes % intervalMinutes;
  final remainder = minutes - lower;
  return switch (mode) {
    'down' => lower,
    'up' => remainder == 0 ? lower : lower + intervalMinutes,
    _ => remainder * 2 < intervalMinutes ? lower : lower + intervalMinutes,
  };
}

/// Counts the complete daily overtime candidate only after it reaches the
/// configured threshold; the threshold itself is not deducted from minutes.
int applyOvertimeMinimum(int candidateMinutes, int minimumMinutes) {
  if (candidateMinutes < 0 || minimumMinutes < 0 || minimumMinutes > 1440) {
    throw ArgumentError('Invalid minimum overtime policy');
  }
  return candidateMinutes < minimumMinutes ? 0 : candidateMinutes;
}

final class AttendanceDayResult {
  const AttendanceDayResult({
    required this.workedMinutes,
    required this.nightWorkMinutes,
    required this.paidBreakMinutes,
    required this.unpaidBreakMinutes,
    required this.lateMinutes,
    required this.leftEarlyMinutes,
    required this.overtimeBeforeMinutes,
    required this.overtimeAfterMinutes,
    required this.reviewableOvertimeBeforeMinutes,
    required this.reviewableOvertimeAfterMinutes,
    required this.missingEventIds,
    required this.duplicateEventIds,
    required this.invalidEventIds,
    required this.firstIn,
    required this.lastOut,
  });

  final int workedMinutes;
  final int nightWorkMinutes;
  final int paidBreakMinutes;
  final int unpaidBreakMinutes;
  final int lateMinutes;
  final int leftEarlyMinutes;
  final int overtimeBeforeMinutes;
  final int overtimeAfterMinutes;
  final int reviewableOvertimeBeforeMinutes;
  final int reviewableOvertimeAfterMinutes;
  final List<String> missingEventIds;
  final List<String> duplicateEventIds;
  final List<String> invalidEventIds;
  final DateTime? firstIn;
  final DateTime? lastOut;
}

AttendanceDayResult calculateAttendanceDay(
  Iterable<AttendanceEvent> source, {
  AttendanceSchedule? schedule,
  bool paidBreaks = false,
  List<(DateTime, DateTime)> nightWindows = const [],
}) {
  final events = source.toList()
    ..sort((a, b) {
      final time = a.at.compareTo(b.at);
      return time == 0 ? a.id.compareTo(b.id) : time;
    });
  final seen = <String>{};
  final duplicates = <String>[];
  final unique = <AttendanceEvent>[];
  for (final event in events) {
    final key = '${event.at.toUtc().microsecondsSinceEpoch}:${event.kind}';
    if (!seen.add(key)) {
      duplicates.add(event.id);
    } else {
      unique.add(event);
    }
  }

  var workedSeconds = 0;
  var workedRemainderMicros = 0;
  var nightWorkSeconds = 0;
  var nightWorkRemainderMicros = 0;
  var paidBreakSeconds = 0;
  var paidBreakRemainderMicros = 0;
  var unpaidBreakSeconds = 0;
  var unpaidBreakRemainderMicros = 0;
  var segmentStart = <DateTime>[];
  var firstIn = <DateTime>[];
  var lastOut = <DateTime>[];
  var openBreak = false;
  String? openClockEvent;
  String? openBreakEvent;
  DateTime? openBreakStartedAt;
  final missing = <String>[];
  final invalid = <String>[];
  final workSegments = <(DateTime, DateTime)>[];

  void closeWork(DateTime end, String eventId) {
    if (segmentStart case [final DateTime start]) {
      if (end.isBefore(start)) {
        invalid.add(eventId);
      } else {
        workedSeconds += end.difference(start).inSeconds;
        workedRemainderMicros +=
            end.difference(start).inMicroseconds % _microsecondsPerSecond;
        workSegments.add((start, end));
      }
      segmentStart = [];
    }
  }

  for (final event in unique) {
    switch (event.kind) {
      case 'in':
        if (segmentStart.isNotEmpty || openBreak) {
          invalid.add(event.id);
        } else {
          segmentStart = [event.at];
          openClockEvent = event.id;
          firstIn = firstIn.isEmpty ? [event.at] : firstIn;
          openBreak = false;
        }
      case 'out':
        if (segmentStart.isEmpty || openBreak) {
          missing.add(event.id);
        } else {
          closeWork(event.at, event.id);
          lastOut = [event.at];
          openClockEvent = null;
          openBreak = false;
        }
      case 'break_start':
        if (segmentStart.isEmpty || openBreak) {
          invalid.add(event.id);
        } else {
          closeWork(event.at, event.id);
          openBreak = true;
          openBreakEvent = event.id;
          openBreakStartedAt = event.at;
          openClockEvent = null;
        }
      case 'break_end':
        if (!openBreak) {
          invalid.add(event.id);
        } else {
          final breakStart = openBreakStartedAt;
          if (breakStart != null && !event.at.isBefore(breakStart)) {
            final duration = event.at.difference(breakStart).inSeconds;
            final remainderMicros =
                event.at.difference(breakStart).inMicroseconds %
                _microsecondsPerSecond;
            if (paidBreaks) {
              paidBreakSeconds += duration;
              paidBreakRemainderMicros += remainderMicros;
              workedSeconds += duration;
              workedRemainderMicros += remainderMicros;
              workSegments.add((breakStart, event.at));
            } else {
              unpaidBreakSeconds += duration;
              unpaidBreakRemainderMicros += remainderMicros;
            }
          }
          segmentStart = [event.at];
          openClockEvent = event.id;
          openBreak = false;
          openBreakEvent = null;
          openBreakStartedAt = null;
        }
      default:
        invalid.add(event.id);
    }
  }

  if (segmentStart.isNotEmpty && openClockEvent != null) {
    missing.add(openClockEvent);
  }
  if (openBreak && openBreakEvent != null) missing.add(openBreakEvent);

  var late = 0;
  var early = 0;
  var before = 0;
  var after = 0;
  var beforeSeconds = 0;
  var beforeRemainderMicros = 0;
  var afterSeconds = 0;
  var afterRemainderMicros = 0;
  var reviewableBefore = 0;
  var reviewableAfter = 0;
  if (schedule case final AttendanceSchedule value) {
    final grace = Duration(minutes: value.graceMinutes);
    if (firstIn case [final DateTime first]) {
      final lateBy = first.difference(value.startsAt.add(grace)).inMinutes;
      if (lateBy > 0) late = lateBy;
    }
    if (lastOut case [final DateTime last]) {
      final earlyBy = value.endsAt.difference(last).inMinutes;
      if (earlyBy > 0) early = earlyBy;
    }
    for (final segment in workSegments) {
      if (segment.$1.isBefore(value.startsAt)) {
        final end = segment.$2.isBefore(value.startsAt)
            ? segment.$2
            : value.startsAt;
        if (end.isAfter(segment.$1)) {
          beforeSeconds += end.difference(segment.$1).inSeconds;
          beforeRemainderMicros +=
              end.difference(segment.$1).inMicroseconds %
              _microsecondsPerSecond;
        }
      }
      if (segment.$2.isAfter(value.endsAt)) {
        final start = segment.$1.isAfter(value.endsAt)
            ? segment.$1
            : value.endsAt;
        if (segment.$2.isAfter(start)) {
          afterSeconds += segment.$2.difference(start).inSeconds;
          afterRemainderMicros +=
              segment.$2.difference(start).inMicroseconds %
              _microsecondsPerSecond;
        }
      }
    }
    before =
        (beforeSeconds * _microsecondsPerSecond +
            beforeRemainderMicros) ~/
        _microsecondsPerMinute;
    after = (afterSeconds * _microsecondsPerSecond + afterRemainderMicros) ~/
        _microsecondsPerMinute;
    reviewableBefore = before > value.beforeShiftGraceMinutes
        ? before - value.beforeShiftGraceMinutes
        : 0;
    reviewableAfter = after > value.afterShiftGraceMinutes
        ? after - value.afterShiftGraceMinutes
        : 0;
  }

  for (final segment in workSegments) {
    final overlaps = <(DateTime, DateTime)>[];
    for (final window in nightWindows) {
      final start = segment.$1.isAfter(window.$1) ? segment.$1 : window.$1;
      final end = segment.$2.isBefore(window.$2) ? segment.$2 : window.$2;
      if (end.isAfter(start)) overlaps.add((start, end));
    }
    overlaps.sort((a, b) => a.$1.compareTo(b.$1));
    DateTime? start;
    DateTime? end;
    for (final overlap in overlaps) {
      if (start == null || end == null) {
        start = overlap.$1;
        end = overlap.$2;
      } else if (!overlap.$1.isAfter(end)) {
        if (overlap.$2.isAfter(end)) end = overlap.$2;
      } else {
        nightWorkSeconds += end.difference(start).inSeconds;
        nightWorkRemainderMicros +=
            end.difference(start).inMicroseconds %
            _microsecondsPerSecond;
        start = overlap.$1;
        end = overlap.$2;
      }
    }
    if (start != null && end != null) {
      nightWorkSeconds += end.difference(start).inSeconds;
      nightWorkRemainderMicros +=
          end.difference(start).inMicroseconds %
          _microsecondsPerSecond;
    }
  }

  return AttendanceDayResult(
    workedMinutes: workedSeconds ~/ 60 +
        ((workedSeconds % 60) * _microsecondsPerSecond +
                workedRemainderMicros) ~/
            _microsecondsPerMinute,
    nightWorkMinutes:
        (nightWorkSeconds * _microsecondsPerSecond +
            nightWorkRemainderMicros) ~/
        _microsecondsPerMinute,
    paidBreakMinutes:
        (paidBreakSeconds * _microsecondsPerSecond +
            paidBreakRemainderMicros) ~/
        _microsecondsPerMinute,
    unpaidBreakMinutes:
        (unpaidBreakSeconds * _microsecondsPerSecond +
            unpaidBreakRemainderMicros) ~/
        _microsecondsPerMinute,
    lateMinutes: late,
    leftEarlyMinutes: early,
    overtimeBeforeMinutes: before,
    overtimeAfterMinutes: after,
    reviewableOvertimeBeforeMinutes: reviewableBefore,
    reviewableOvertimeAfterMinutes: reviewableAfter,
    missingEventIds: List.unmodifiable(missing),
    duplicateEventIds: List.unmodifiable(duplicates),
    invalidEventIds: List.unmodifiable(invalid),
    firstIn: firstIn.firstOrNull,
    lastOut: lastOut.firstOrNull,
  );
}

