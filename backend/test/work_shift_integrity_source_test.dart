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
  final timeline = File('lib/src/data/schedule_timeline.dart').readAsStringSync();

  group('T041 work shift integrity source coverage (NOT RUN)', () {
    test('schedule request routes retain their methods and delegate scoped inputs', () {
      expect(request, contains(r"'/v1/companies/($directoryUuid)/employees/($directoryUuid)/work-schedules(/one-day)?"));
      expect(request, contains(r"'/v1/companies/($directoryUuid)/work-schedules/calendar"));
      expect(request, contains(r"'/v1/companies/($directoryUuid)/work-schedules/assignments"));
      expect(request, contains(r"'/v1/companies/($directoryUuid)/work-schedules/swaps"));

      final historyAndChange = section(
        request,
        'final employee = match.group(2)!.toLowerCase();',
        '  ({int limit, String? cursor}) _historyPagination(',
      );
      expect(historyAndChange, contains('schedules.history('));
      expect(historyAndChange, contains('actor: actor'));
      expect(historyAndChange, contains('company: company'));
      expect(historyAndChange, contains('employee: employee'));
      expect(historyAndChange, contains('oneDay: oneDay'));
      expectInOrder(historyAndChange, [
        "if (request.method == 'GET')",
        'limit: pagination.limit',
        'cursor: pagination.cursor',
        "if (request.method == 'POST')",
        'operation: operationId(request)',
        'version: expectedVersion(request)',
        'effectiveFrom: effectiveFrom',
        'schedule: schedule',
        'overrideKind: overrideKind',
      ]);
      expect(historyAndChange, contains("'work' => _oneDaySchedule(body, effectiveFrom)"));
      expect(historyAndChange, contains("'rest' || 'inherit' => {'reason': _text(body['reason'], max: 500)}"));
    });

    test('request validation rejects malformed dates, history windows, and calendar scope', () {
      final pagination = section(
        request,
        '({int limit, String? cursor}) _historyPagination(',
        'Future<Map<String, dynamic>> _readCalendar(',
      );
      expect(pagination, contains("!{'limit', 'cursor'}.contains(key)"));
      expect(pagination, contains('limit < 1 || limit > 100'));
      expect(pagination, contains('limitValues.length != 1'));
      expect(pagination, contains('cursorValues.length != 1'));
      expect(pagination, contains('cursor.length > 4096'));
      expect(pagination, contains(r"^[A-Za-z0-9_-]+$"));

      final calendar = section(
        request,
        'Future<Map<String, dynamic>> _readCalendar(',
        'String _overrideKind(',
      );
      expect(calendar, contains('span < 0 ||'));
      expect(calendar, contains('span >= 42'));
      expect(calendar, contains('page < 1'));
      expect(calendar, contains('page > 1000000'));
      expect(calendar, contains('pageSize < 1'));
      expect(calendar, contains('pageSize > 20'));
      expect(calendar, contains(r"'^$directoryUuid\u0024'"));

      final primitives = section(
        request,
        'String? _time(Object? value)',
        'Future<Map<String, dynamic>> _body(',
      );
      expect(primitives, contains(r"^\d{4}-\d{2}-\d{2}$"));
      expect(primitives, contains("throw const FormatException('Invalid effective date')"));
      expect(primitives, contains(r'^([01]\d|2[0-3]):[0-5]\d$'));
    });

    test('schedule fields and one-day changes enforce supported values and boundaries', () {
      final parser = section(
        request,
        'Map<String, Object?> parseShiftRequestChange(',
        'Map<String, Object?> _oneDaySchedule(',
      );
      expect(parser, contains("_text(change['reason'], required: true)"));
      expect(parser, contains("kind == 'rest'"));
      expect(parser, contains("kind != 'work'"));
      expect(parser, contains("change['schedule'] is! Map<String, dynamic>"));
      expect(parser, contains('Unsupported shift request schedule field'));
      expect(parser, contains("_oneDaySchedule(schedule, effectiveOn)"));

      final schedule = section(
        request,
        'Map<String, Object?> _schedule(Map<String, dynamic> body)',
        'int? _requiredWorkMinutes(',
      );
      expect(schedule, contains('days.isEmpty'));
      expect(schedule, contains('days.length > 7'));
      expect(schedule, contains('day < 1 || day > 7'));
      expect(schedule, contains('days.toSet().length != days.length'));
      expect(schedule, contains("!_types.contains(type)"));
      expect(schedule, contains('graceMinutes > 180'));
      expect(schedule, contains("!{'paid', 'unpaid'}.contains(breakPolicy)"));

      final bounds = section(
        request,
        'int? _requiredWorkMinutes(',
        'List<Map<String, Object?>>? _segments(',
      );
      expect(bounds, contains('value < 1 || value > 1440'));
      expect(bounds, contains('minutes < 0 || minutes > 180'));
      expect(bounds, contains('!{0, 1, 5, 10, 15}.contains(minutes)'));
      expect(bounds, contains("!{'nearest', 'down', 'up'}.contains(mode)"));
      expect(bounds, contains('minutes < 0 || minutes > 1440'));
    });

    test('requests retain current denial and conflict response contracts', () {
      expect(request, contains("jsonReply(request.response, 401, {'error': 'unauthorized'})"));
      expect(request, contains("jsonReply(request.response, 403, {'error': 'forbidden'})"));
      expect(request, contains("jsonReply(request.response, 409, {'error': 'attendance_period_closed'})"));
      expect(request, contains("jsonReply(request.response, 409, {'error': 'work_schedule_not_assigned'})"));
      expect(request, contains("'error': 'work_schedule_overlap'"));
      expect(request, contains("jsonReply(request.response, 409, {'error': 'employee_conflict'})"));
      expect(request, contains("jsonReply(request.response, 400, {'error': 'invalid_schedule'})"));
      expect(request, contains("jsonReply(request.response, 405, {'error': 'method_not_allowed'})"));
    });

    test('history is company and employee scoped, ordered, and cursor-bound for replay-safe paging', () {
      final history = section(
        schedules,
        'Future<Map<String, dynamic>> history({',
        'Future<String> _encodeHistoryCursor(',
      );
      expect(history, contains('limit < 1 || limit > 100'));
      expect(history, contains('hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'));
      expect(history, contains('company_id=CAST(@company AS uuid)'));
      expect(history, contains('employee_id=CAST(@employee AS uuid)'));
      expect(history, contains('ORDER BY effective_from DESC,created_at DESC,id DESC'));
      expect(history, contains("'changes': result, 'next_cursor': nextCursor"));
      expect(history, contains("'effective_from': row[1]"));
      expect(history, contains("'created_at': row[3]"));
      expect(history, contains('limit + 1'));

      final decode = section(
        schedules,
        'Future<Map<String, dynamic>?> _decodeHistoryCursor(',
        'Future<Map<String, dynamic>> change(',
      );
      expect(decode, contains("decoded['actor'] != actor.toLowerCase()"));
      expect(decode, contains("decoded['company'] != company.toLowerCase()"));
      expect(decode, contains("decoded['employee'] != employee.toLowerCase()"));
      expect(decode, contains("decoded['history_kind'] != (oneDay ? 'one_day' : 'recurring')"));
      expect(decode, contains("decoded['limit'] != limit"));
      expect(decode, contains('expiresAt <= now'));
      expect(decode, contains('throw const InvalidScheduleHistoryQuery()'));
    });

    test('calendar and writes enforce company and branch permissions before scoped reads or mutation', () {
      final calendar = section(
        schedules,
        'Future<Map<String, dynamic>> calendar({',
        'Future<Map<String, dynamic>> history({',
      );
      expect(calendar, contains("hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"));
      expect(calendar, contains("hr.can_access(CAST(@company AS uuid),'branch.read')"));
      expect(calendar, contains("hr.can_access(CAST(@company AS uuid),'branch.manage')"));
      expect(calendar, contains('branch != null && permissions.single[1] != true'));
      expect(calendar, contains('e.company_id=CAST(@company AS uuid)'));
      expect(calendar, contains('e.branch_id=CAST(@branch AS uuid)'));

      final change = section(
        schedules,
        'Future<Map<String, dynamic>> change({',
        'Future<Map<String, dynamic>> assignGroup({',
      );
      expect(change, contains("permission: 'employee.manage'"));
      expect(change, contains('scopeEmployee: employee'));
      expect(change, contains("scopePermissions: ['employee.manage', 'employee.read_sensitive']"));
      expect(change, contains('hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid)'));
      expect(change, contains('await lockAttendanceCompany(tx, company)'));
      expect(change, contains('version=@version'));
      expect(change, contains('archived_at IS NULL'));

      final groupAndSwap = section(
        schedules,
        'Future<Map<String, dynamic>> assignGroup({',
        'Future<Map<String, Object?>?> _recurringScheduleAt(',
      );
      expect(groupAndSwap, contains("permission: 'employee.manage'"));
      expect(groupAndSwap, contains('hr.can_access(CAST(@company AS uuid)'));
      expect(groupAndSwap, contains('e.company_id=CAST(@company AS uuid)'));
      expect(groupAndSwap, contains('await lockAttendanceCompany(tx, company)'));
    });

    test('operation replay fingerprints inputs and integrity checks run inside schedule writes', () {
      final change = section(
        schedules,
        'Future<Map<String, dynamic>> change({',
        'Future<Map<String, dynamic>> assignGroup({',
      );
      expectInOrder(change, [
        '=> operations.apply(',
        'operation: operation',
        "'employee.work_schedule.change'",
        'cipher.fingerprint(jsonEncode(schedule))',
        'mutate: (tx) async {',
        'await lockAttendanceCompany(tx, company)',
        'return _appendChange(',
      ]);
      expect(schedules, contains('requireNoNewScheduleConflicts('));
      expect(schedules, contains('ScheduleTouchesClosedAttendance'));
      expect(conflicts, contains('introducedShiftOverlap(previous, proposed)'));
      expect(conflicts, contains('if (conflict != null) throw WorkScheduleConflict(later, conflict)'));
      expect(conflicts, contains('required String company'));
      expect(conflicts, contains('required String employee'));
    });

    test('schedule conflict holidays resolve for the employee branch and employment type', () {
      final helper = section(
        conflicts,
        'final holidays = await readScheduleHolidays(',
        'for (final day in checks) {',
      );
      expect(helper, contains('company: company'));
      expect(helper, contains('employee: employee'));

      final employeeResolver = section(
        timeline,
        'Future<Map<String, Map<String, Map<String, dynamic>>>>\nreadScheduleHolidaysByEmployee(',
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
      );
      expect(employeeResolver, contains('e.company_id=CAST(@company AS uuid)'));
      expect(employeeResolver, contains('e.id=ANY(CAST(@employees AS uuid[]))'));
      expect(employeeResolver, contains('e.branch_id::text'));
      expect(employeeResolver, contains('employment_type'));
      expect(employeeResolver, contains('hr.attendance_has_hidden_type_holiday_rule'));
      expect(employeeResolver, contains('hr.attendance_holiday_branch_rule_may_apply'));
      expect(employeeResolver, contains('holiday_branch_id_snapshot'));
      expect(employeeResolver, contains('employment_type_id_at_close'));
      expect(employeeResolver, contains("'source_kind': 'employment_type'"));
      expect(employeeResolver, contains('attendance_period_holiday_snapshot'));
      expect(employeeResolver, contains("'company': company"));
      expect(employeeResolver, contains("'employees': employees"));
    });
  });
}
