import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void expectInOrder(String source, List<String> markers) {
  var previous = -1;
  for (final marker in markers) {
    final next = source.indexOf(marker, previous + 1);
    expect(next, greaterThan(previous), reason: 'Expected source order: $marker');
    previous = next;
  }
}

void main() {
  final request = File(
    'lib/src/infrastructure/employee_work_schedule_request.dart',
  ).readAsStringSync();
  final schedules = File('lib/src/data/employee_work_schedules.dart')
      .readAsStringSync();
  final conflicts = File('lib/src/data/work_schedule_conflicts.dart')
      .readAsStringSync();
  final ui = File(
    '../desktop/lib/presentation/employee_work_schedule.dart',
  ).readAsStringSync();

  group('T043 bulk shift integrity source coverage (NOT RUN)', () {
    test('group preview route validates the request and returns the preview contract', () {
      expect(request, contains("'/v1/companies/($directoryUuid)/work-schedules/assignments"));
      final groupRoute = section(
        request,
        'if (group != null) {',
        'if (calendar != null) {',
      );
      expect(groupRoute, contains("final effectiveFrom = _date(body['effective_from'])"));
      expect(groupRoute, contains("body['preview_only'] is! bool"));
      expectInOrder(groupRoute, [
        "if (body['preview_only'] == true)",
        'schedules.previewGroup(',
        'effectiveFrom: effectiveFrom',
        "'assignment': {'preview_only': true, ...preview}",
        'schedules.assignGroup(',
      ]);
      expect(groupRoute, contains('schedule: _schedule(body)'));
    });

    test('preview and final writes enforce company scope, permissions, and effective date', () {
      final preview = section(
        schedules,
        'Future<Map<String, dynamic>> previewGroup({',
        'List<String> _validatedGroup({',
      );
      expect(preview, contains("hr.can_access(CAST(@company AS uuid),'employee.manage')"));
      expect(preview, contains("hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"));
      expect(preview, contains('hr.employee_has_access(CAST(@company AS uuid)'));
      expect(preview, contains('hr.attendance_branch_is_active('));
      expect(preview, contains('_groupEmployeeRows('));
      expect(preview, contains('_requireEligibleGroup(employeeRows, employeeIds)'));
      expect(preview, contains('effectiveFrom: effectiveFrom'));
      expect(preview, contains('final hireDate = row[3] as String;'));
      expect(preview, contains('hireDate: hireDate'));

      final groupValidation = section(
        schedules,
        'List<String> _validatedGroup({',
        'Future<List<dynamic>> _groupEmployeeRows(',
      );
      expect(groupValidation, contains('DateTime.tryParse(effectiveFrom)'));
      expect(groupValidation, contains('scheduleDateKey(firstScheduleDate)'));
      expect(groupValidation, contains('scheduleDateKey(lastScheduleDate)'));
      final employeeRows = section(
        schedules,
        'Future<List<dynamic>> _groupEmployeeRows(',
        'Future<Map<String, dynamic>> swapSchedules({',
      );
      expect(employeeRows, contains('e.company_id=CAST(@company AS uuid)'));
      expect(employeeRows, contains('e.archived_at IS NULL'));
      expect(employeeRows, contains('e.branch_id::text'));

      final assignment = section(
        schedules,
        'Future<Map<String, dynamic>> assignGroup({',
        'Future<Map<String, dynamic>> swapSchedules({',
      );
      expect(assignment, contains("permission: 'employee.manage'"));
      expect(assignment, contains("scopePermissions: const ['employee.manage', 'employee.read_sensitive']"));
      expect(assignment, contains('requireActiveBranches: true'));
      expect(assignment, contains('resolveScopeBranches: (tx) async'));
      expect(assignment, contains('await lockAttendanceCompany(tx, company)'));
      expect(assignment, contains('effectiveFrom: effectiveFrom'));
      expect(assignment, contains('hireDate: row[3] as String'));
    });

    test('preview collects every selected employee conflict with date and time details', () {
      final preview = section(
        schedules,
        'Future<Map<String, dynamic>> previewGroup({',
        'List<String> _validatedGroup({',
      );
      expect(preview, contains('for (final row in employeeRows)'));
      expect(preview, contains('collectNewScheduleConflicts('));
      expect(preview, contains('for (final conflict in employeeConflicts)'));
      expect(preview, contains("'employee_id'"));
      expect(preview, contains("'date'"));
      expect(preview, contains("'start_time'"));
      expect(preview, contains("'end_time'"));
      expect(preview, contains('shiftClockTime(conflict.overlap.start)'));
      expect(preview, contains('shiftClockTime(conflict.overlap.end)'));
      expect(preview, contains("'eligible_count'"));

      expect(conflicts, contains('Future<List<WorkScheduleConflict>> collectNewScheduleConflicts('));
      expect(conflicts, contains('for (final overlap in proposed)'));
      expect(conflicts, contains('final alreadyCovered = previous.any('));
      expect(conflicts, contains('existing.start <= overlap.start && existing.end >= overlap.end'));
      expect(conflicts, contains('if (!alreadyCovered)'));
      expect(conflicts, contains('conflicts.add(WorkScheduleConflict(later, overlap))'));
      expect(conflicts, contains('return conflicts;'));
    });

    test('group review displays conflicts and blocks commit until a clean preview succeeds', () {
      expect(ui, contains("'preview_only': true"));
      expect(ui, contains("preview['preview_only'] != true"));
      expect(ui, contains("preview['conflicts']"));
      expect(ui, contains('_groupConflictEmployeeLabel(conflict[\'employee_id\'])'));
      expect(ui, contains("conflict['date']"));
      expect(ui, contains("conflict['start_time']"));
      expect(ui, contains("conflict['end_time']"));
      expect(ui, contains('_groupPreviewConflicts.isNotEmpty'));
      expect(ui, contains('!_groupPreviewReady'));
      expect(ui, contains('final schedule = _scheduleDraft();'));
      expect(ui, contains('schedule: schedule,'));
      expect(ui, contains("'preview_only': true"));
    });

    test('final group assignment revalidates conflicts inside its atomic mutation', () {
      final assignment = section(
        schedules,
        'Future<Map<String, dynamic>> assignGroup({',
        'Future<Map<String, dynamic>> swapSchedules({',
      );
      expectInOrder(assignment, [
        '=> operations.apply(',
        'mutate: (tx) async {',
        'await lockAttendanceCompany(tx, company)',
        'for (final row in employeeRows)',
        'await _appendChange(',
      ]);
      final appendChange = section(
        schedules,
        'Future<Map<String, dynamic>> _appendChange(',
        'Future<String?> _requireUnclosedScheduleDates(',
      );
      expectInOrder(appendChange, [
        'await _requireUnclosedScheduleDates(',
        'await requireNoNewScheduleConflicts(',
        'final encrypted = await cipher.encrypt(',
        'final updated = await tx.execute(',
      ]);
    });
  });
}
