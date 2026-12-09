import 'package:postgres/postgres.dart';

import '../application/work_schedule_on_date.dart';
import '../application/work_schedule_overlap.dart';
import '../security/field_cipher.dart';
import 'schedule_timeline.dart';

final class WorkScheduleConflict implements Exception {
  const WorkScheduleConflict(this.date, this.overlap);

  final String date;
  final ShiftOverlap overlap;
}

Future<void> requireNoNewScheduleConflicts(
  Session tx,
  FieldCipher cipher, {
  required String company,
  required String employee,
  required String hireDate,
  required String effectiveFrom,
  required Map<String, Object?> draft,
  required String? overrideKind,
  required String? nextRevision,
}) async {
  final conflicts = await collectNewScheduleConflicts(
    tx,
    cipher,
    company: company,
    employee: employee,
    hireDate: hireDate,
    effectiveFrom: effectiveFrom,
    draft: draft,
    overrideKind: overrideKind,
    nextRevision: nextRevision,
  );
  if (conflicts.isNotEmpty) {
    final conflict = conflicts.first;
    throw WorkScheduleConflict(conflict.date, conflict.overlap);
  }
}

/// Returns every overlap newly introduced by a proposed schedule change.
///
/// Unlike [requireNoNewScheduleConflicts], this collector does not throw when
/// it finds an overlap, so bulk preview can report conflicts for all selected
/// employees in one response. Final writes should continue to use the throwing
/// helper above.
Future<List<WorkScheduleConflict>> collectNewScheduleConflicts(
  Session tx,
  FieldCipher cipher, {
  required String company,
  required String employee,
  required String hireDate,
  required String effectiveFrom,
  required Map<String, Object?> draft,
  required String? overrideKind,
  required String? nextRevision,
}) async {
  final effective = DateTime.parse('${effectiveFrom}T00:00:00Z');
  final firstWorkDate = DateTime.parse('${hireDate}T00:00:00Z');
  final validationStart = effective.isAfter(firstWorkDate)
      ? effective
      : firstWorkDate;
  final boundary = nextRevision == null
      ? null
      : DateTime.parse('${nextRevision}T00:00:00Z');
  if (overrideKind != null && effective.isBefore(firstWorkDate)) return [];
  if (boundary != null && !boundary.isAfter(validationStart)) return [];

  List<DateTime> checks;
  if (overrideKind != null) {
    checks = oneDayOverlapChecks(effective);
  } else {
    final existing = await readScheduleTimelines(
      tx,
      cipher,
      company: company,
      employees: [employee],
      from: effectiveFrom,
      to: effectiveFrom,
    );
    final specialDates = await _specialDates(
      tx,
      company: company,
      employee: employee,
      from: validationStart.isAfter(firstScheduleDate)
          ? scheduleDateKey(validationStart.subtract(scheduleDay))
          : scheduleDateKey(validationStart),
      to: nextRevision ?? scheduleDateKey(lastScheduleDate),
    );
    checks = recurringOverlapChecks(
      from: validationStart,
      nextRevision: boundary,
      specialDates: specialDates,
      oldWeeks: _rotationWeeks(existing[employee]!.regularOnDay(effectiveFrom)),
      newWeeks: _rotationWeeks(draft),
    );
  }
  checks = checks.where((date) => !date.isBefore(firstWorkDate)).toList();
  if (checks.isEmpty) return [];

  final from = scheduleDateKey(checks.first);
  final to = scheduleDateKey(checks.last.add(scheduleDay));
  final timelines = await readScheduleTimelines(
    tx,
    cipher,
    company: company,
    employees: [employee],
    from: from,
    to: to,
  );
  final timeline = timelines[employee]!;
  final holidays = await readScheduleHolidays(
    tx,
    company: company,
    from: from,
    to: to,
    // Conflict decisions must use the same branch, employee, and period
    // snapshot applicability as the calendar for this employee.
    employee: employee,
  );
  final replacement = {
    ...draft,
    'effective_from': effectiveFrom,
    'override_kind': ?overrideKind,
  };

  Map<String, dynamic>? resolvedDraft(String date) {
    if (overrideKind != null) {
      return date == effectiveFrom
          ? applyScheduleOverride(timeline.regularOnDay(date), replacement)
          : timeline.onDay(date);
    }
    if (date.compareTo(effectiveFrom) < 0 ||
        (nextRevision != null && date.compareTo(nextRevision) >= 0)) {
      return timeline.onDay(date);
    }
    return applyScheduleOverride(
      workScheduleOnDate(replacement, date),
      timeline.overrideOnDay(date),
    );
  }

  final conflicts = <WorkScheduleConflict>[];
  for (final day in checks) {
    final earlier = scheduleDateKey(day);
    final later = scheduleDateKey(day.add(scheduleDay));
    final proposed = overnightShiftOverlaps(
      resolvedDraft(earlier),
      resolvedDraft(later),
      earlierWeekday: day.weekday,
      earlierHoliday: holidays[earlier],
      laterHoliday: holidays[later],
    );
    if (proposed.isEmpty) continue;
    final previous = overnightShiftOverlaps(
      timeline.onDay(earlier),
      timeline.onDay(later),
      earlierWeekday: day.weekday,
      earlierHoliday: holidays[earlier],
      laterHoliday: holidays[later],
    );
    for (final overlap in proposed) {
      final alreadyCovered = previous.any(
        (existing) =>
            existing.start <= overlap.start && existing.end >= overlap.end,
      );
      if (!alreadyCovered) {
        conflicts.add(WorkScheduleConflict(later, overlap));
      }
    }
  }
  return conflicts;
}

int _rotationWeeks(Map<String, dynamic>? draft) {
  final weeks = draft?['rotation_weeks'];
  return weeks is List && weeks.isNotEmpty ? weeks.length : 1;
}

Future<List<DateTime>> _specialDates(
  Session tx, {
  required String company,
  required String employee,
  required String from,
  required String to,
}) async {
  final rows = await tx.execute(
    Sql.named('''
      SELECT effective_from::text
      FROM hr.employee_work_schedule_change
      WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
        AND override_kind IS NOT NULL
        AND effective_from BETWEEN CAST(@from AS date) AND CAST(@to AS date)
      UNION
      SELECT holiday_on::text
      FROM hr.attendance_company_holiday
      WHERE company_id=CAST(@company AS uuid)
        AND holiday_on BETWEEN CAST(@from AS date) AND CAST(@to AS date)
        AND (archived_at IS NULL OR holiday_on <=
          (archived_at AT TIME ZONE 'Asia/Beirut')::date)
    '''),
    parameters: {
      'company': company,
      'employee': employee,
      'from': from,
      'to': to,
    },
  );
  return [for (final row in rows) DateTime.parse('${row[0]}T00:00:00Z')];
}

