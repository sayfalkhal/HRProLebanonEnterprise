Map<String, dynamic>? applyScheduleOverride(
  Map<String, dynamic>? schedule,
  Map<String, dynamic>? override,
) => switch (override?['override_kind']) {
  'work' => override,
  'rest' => {
    ...?schedule,
    'weekdays': const <int>[],
    'ends_next_day': false,
    'override_kind': 'rest',
  },
  _ => schedule,
};

bool holidayRequiresWork(
  Map<String, dynamic>? schedule,
  Map<String, dynamic>? holiday,
) {
  final effectiveHoliday = applicableHolidayOnDate(holiday);
  return switch (schedule?['override_kind']) {
    'work' => effectiveHoliday != null,
    'rest' => false,
    _ => effectiveHoliday?['work_required'] == true,
  };
}

Map<String, dynamic>? applicableHolidayOnDate(Map<String, dynamic>? holiday) {
  if (holiday == null) return null;
  final companyHoliday = holiday['company_holiday'];
  if (companyHoliday is Map) {
    final status = companyHoliday['applicability_status'];
    if (status == null || status == 'applicable') {
      return Map<String, dynamic>.from(companyHoliday);
    }
    final publicReference = holiday['public_reference'];
    return publicReference is Map &&
            publicReference['applicability_status'] == 'applicable'
        ? Map<String, dynamic>.from(publicReference)
        : null;
  }
  final publicReference = holiday['public_reference'];
  if (publicReference is Map) {
    return publicReference['applicability_status'] == 'applicable'
        ? Map<String, dynamic>.from(publicReference)
        : null;
  }
  final scope = holiday['holiday_scope'];
  final status = holiday['applicability_status'];
  if (scope == 'public_reference') {
    return status == 'applicable' ? holiday : null;
  }
  if (scope == 'company') {
    return status == null || status == 'applicable' ? holiday : null;
  }
  return holiday;
}

Map<String, dynamic>? holidayForDisplayOnDate(Map<String, dynamic>? holiday) {
  if (holiday == null) return null;
  final companyHoliday = holiday['company_holiday'];
  if (companyHoliday is Map) return Map<String, dynamic>.from(companyHoliday);
  final publicReference = holiday['public_reference'];
  if (publicReference is Map) return Map<String, dynamic>.from(publicReference);
  return holiday;
}

bool isScheduledWorkday(Map<String, dynamic>? schedule, int weekday) {
  final weekdays = schedule?['weekdays'];
  return weekdays is List && weekdays.contains(weekday);
}

Map<String, dynamic> workScheduleOnDate(
  Map<String, dynamic> change,
  String date,
) {
  final rotationWeeks = change['rotation_weeks'];
  if (change['type'] != 'rotating' ||
      rotationWeeks is! List ||
      rotationWeeks.isEmpty) {
    return change;
  }

  final anchor = DateTime.parse('${change['effective_from']}T00:00:00Z');
  final workDate = DateTime.parse('${date}T00:00:00Z');
  final elapsedDays = workDate.difference(anchor).inDays;
  final rotationIndex = (elapsedDays ~/ 7) % rotationWeeks.length;
  return {
    ...change,
    ...Map<String, dynamic>.from(rotationWeeks[rotationIndex] as Map),
    'rotation_week': rotationIndex + 1,
    'rotation_cycle_weeks': rotationWeeks.length,
  };
}
