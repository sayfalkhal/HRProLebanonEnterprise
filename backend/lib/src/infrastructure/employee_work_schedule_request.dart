import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/overtime_policy.dart';
import '../application/work_schedule_overlap.dart';
import '../data/employee_work_schedules.dart';
import '../data/store.dart';
import '../data/work_schedule_conflicts.dart';
import 'directory_input.dart';

final class EmployeeWorkScheduleRequest {
  EmployeeWorkScheduleRequest(this.store, this.schedules);

  final Store store;
  final EmployeeWorkSchedules schedules;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/work-schedules(/one-day)?\u0024',
    caseSensitive: false,
  );
  static final _calendarRoute = RegExp(
    '/v1/companies/($directoryUuid)/work-schedules/calendar\u0024',
    caseSensitive: false,
  );
  static final _groupRoute = RegExp(
    '/v1/companies/($directoryUuid)/work-schedules/assignments\u0024',
    caseSensitive: false,
  );
  static final _swapRoute = RegExp(
    '/v1/companies/($directoryUuid)/work-schedules/swaps\u0024',
    caseSensitive: false,
  );
  static const _types = {
    'fixed',
    'morning',
    'evening',
    'night',
    'split',
    'flexible',
    'rotating',
    'part_time',
    'open',
  };

  Future<bool> handle(HttpRequest request) async {
    final swap = _swapRoute.matchAsPrefix(request.uri.path);
    final group = _groupRoute.matchAsPrefix(request.uri.path);
    final calendar = _calendarRoute.matchAsPrefix(request.uri.path);
    final match =
        swap ?? group ?? calendar ?? _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (swap != null) {
        if (request.method != 'POST') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        final body = await _body(request);
        final effectiveFrom = _date(body['effective_from']);
        final employeeIds = body['employee_ids'];
        if (employeeIds is! List ||
            employeeIds.length != 2 ||
            employeeIds.any(
              (id) =>
                  id is! String ||
                  !RegExp(
                    '^$directoryUuid\u0024',
                    caseSensitive: false,
                  ).hasMatch(id),
            ) ||
            (employeeIds[0] as String).toLowerCase() ==
                (employeeIds[1] as String).toLowerCase()) {
          throw const FormatException('A schedule swap requires two employees');
        }
        final result = await schedules.swapSchedules(
          actor: actor,
          company: company,
          operation: operationId(request),
          employees: employeeIds.cast<String>(),
          effectiveFrom: effectiveFrom,
        );
        jsonReply(request.response, 201, {'swap': result});
        return true;
      }
      if (group != null) {
        if (request.method != 'POST') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        final body = await _body(request);
        final effectiveFrom = _date(body['effective_from']);
        final employeeIds = body['employee_ids'];
        if (employeeIds is! List ||
            employeeIds.isEmpty ||
            employeeIds.length > 100 ||
            employeeIds.any(
              (id) =>
                  id is! String ||
                  !RegExp(
                    '^$directoryUuid\u0024',
                    caseSensitive: false,
                  ).hasMatch(id),
            )) {
          throw const FormatException('Invalid work schedule group');
        }
        if (body.containsKey('preview_only') &&
            body['preview_only'] is! bool) {
          throw const FormatException('Invalid preview_only flag');
        }
        if (body['preview_only'] == true) {
          final preview = await schedules.previewGroup(
            actor: actor,
            company: company,
            employees: employeeIds.cast<String>(),
            effectiveFrom: effectiveFrom,
            schedule: _schedule(body),
          );
          jsonReply(request.response, 200, {
            'assignment': {'preview_only': true, ...preview},
          });
          return true;
        }
        final assignment = await schedules.assignGroup(
          actor: actor,
          company: company,
          operation: operationId(request),
          employees: employeeIds.cast<String>(),
          effectiveFrom: effectiveFrom,
          schedule: _schedule(body),
        );
        jsonReply(request.response, 201, {'assignment': assignment});
        return true;
      }
      if (calendar != null) {
        if (request.method != 'GET') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        } else {
          jsonReply(request.response, 200, {
            'calendar': await _readCalendar(request, actor, company),
          });
        }
        return true;
      }
      final employee = match.group(2)!.toLowerCase();
      final oneDay = match.group(3) != null;
      if (request.method == 'GET') {
        late final ({int limit, String? cursor}) pagination;
        try {
          pagination = _historyPagination(request.uri);
        } on FormatException {
          jsonReply(request.response, 400, {
            'error': 'invalid_schedule_history_query',
          });
          return true;
        }
        try {
          jsonReply(
            request.response,
            200,
            await schedules.history(
              actor: actor,
              company: company,
              employee: employee,
              oneDay: oneDay,
              limit: pagination.limit,
              cursor: pagination.cursor,
            ),
          );
        } on InvalidScheduleHistoryQuery {
          jsonReply(request.response, 400, {
            'error': 'invalid_schedule_history_query',
          });
        }
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final effectiveFrom = _date(body['effective_from']);
        final overrideKind = oneDay
            ? _overrideKind(body['override_kind'])
            : null;
        final schedule = switch (overrideKind) {
          'work' => _oneDaySchedule(body, effectiveFrom),
          'rest' || 'inherit' => {'reason': _text(body['reason'], max: 500)},
          _ => _schedule(body),
        };
        final created = await schedules.change(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          version: expectedVersion(request),
          effectiveFrom: effectiveFrom,
          schedule: schedule,
          overrideKind: overrideKind,
        );
        jsonReply(request.response, 201, {'change': created});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on ScheduleTouchesClosedAttendance {
      jsonReply(request.response, 409, {'error': 'attendance_period_closed'});
    } on WorkScheduleNotAssigned {
      jsonReply(request.response, 409, {'error': 'work_schedule_not_assigned'});
    } on WorkScheduleConflict catch (error) {
      jsonReply(request.response, 409, {
        'error': 'work_schedule_overlap',
        'date': error.date,
        'start_time': shiftClockTime(error.overlap.start),
        'end_time': shiftClockTime(error.overlap.end),
      });
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_schedule'});
        default:
          rethrow;
      }
    }
    return true;
  }

  ({int limit, String? cursor}) _historyPagination(Uri uri) {
    const defaultLimit = 100;
    final parameters = uri.queryParametersAll;
    if (parameters.keys.any((key) => !{'limit', 'cursor'}.contains(key))) {
      throw const FormatException('Unsupported schedule history query');
    }
    final limitValues = parameters['limit'];
    final limit = limitValues == null
        ? defaultLimit
        : limitValues.length != 1
        ? null
        : int.tryParse(limitValues.single);
    if (limit == null || limit < 1 || limit > 100) {
      throw const FormatException('Invalid schedule history limit');
    }
    final cursorValues = parameters['cursor'];
    if (cursorValues == null) return (limit: limit, cursor: null);
    if (cursorValues.length != 1) {
      throw const FormatException('Invalid schedule history cursor');
    }
    final cursor = cursorValues.single;
    if (cursor.isEmpty ||
        cursor.length > 4096 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(cursor)) {
      throw const FormatException('Invalid schedule history cursor');
    }
    return (limit: limit, cursor: cursor);
  }

  Future<Map<String, dynamic>> _readCalendar(
    HttpRequest request,
    String actor,
    String company,
  ) {
    final query = request.uri.queryParameters;
    final from = _date(query['from']);
    final to = _date(query['to']);
    final span = DateTime.parse(
      '${to}T00:00:00Z',
    ).difference(DateTime.parse('${from}T00:00:00Z')).inDays;
    final page = int.tryParse(query['page'] ?? '1');
    final pageSize = int.tryParse(query['page_size'] ?? '12');
    final branch = query['branch'];
    if (span < 0 ||
        span >= 42 ||
        page == null ||
        page < 1 ||
        page > 1000000 ||
        pageSize == null ||
        pageSize < 1 ||
        pageSize > 20 ||
        (branch != null &&
            !RegExp(
              '^$directoryUuid\u0024',
              caseSensitive: false,
            ).hasMatch(branch))) {
      throw const FormatException('Invalid schedule calendar range or page');
    }
    return schedules.calendar(
      actor: actor,
      company: company,
      from: from,
      to: to,
      page: page,
      pageSize: pageSize,
      branch: branch,
    );
  }

  String _overrideKind(Object? value) {
    if (value is! String || !{'work', 'rest', 'inherit'}.contains(value)) {
      throw const FormatException('Invalid one-day schedule action');
    }
    return value;
  }

  Map<String, Object?> parseShiftRequestChange(
    String effectiveOn,
    Map<String, dynamic> change,
  ) {
    final reason = _text(change['reason'], required: true);
    final kind = change['override_kind'];
    if (kind == 'rest') {
      if (change.keys.toSet().difference({'override_kind', 'reason'}).isNotEmpty) {
        throw const FormatException('Invalid shift request change fields');
      }
      return {'override_kind': 'rest', 'reason': reason};
    }
    if (kind != 'work' ||
        change.keys.toSet().difference({'override_kind', 'schedule', 'reason'}).isNotEmpty ||
        change['schedule'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid shift request change');
    }
    final schedule = change['schedule'] as Map<String, dynamic>;
    const scheduleFields = {
      'name','type','start_time','end_time','ends_next_day','break_policy',
      'grace_minutes','before_shift_grace_minutes','after_shift_grace_minutes',
      'rounding_interval_minutes','rounding_mode','minimum_overtime_minutes',
      'overtime_multipliers','segments','rotation_weeks','breaks',
      'required_work_minutes',
    };
    if (schedule.keys.any((field) => !scheduleFields.contains(field))) {
      throw const FormatException('Unsupported shift request schedule field');
    }
    final normalizedSchedule = _oneDaySchedule(schedule, effectiveOn)
      ..remove('reason');
    return {
      'override_kind': 'work',
      'reason': reason,
      'schedule': normalizedSchedule,
    };
  }

  Map<String, Object?> _oneDaySchedule(Map<String, dynamic> body, String date) {
    if (body['type'] == 'rotating') {
      throw const FormatException('One-day schedules cannot rotate');
    }
    return _schedule({
      ...body,
      'weekdays': [DateTime.parse('${date}T00:00:00Z').weekday],
    });
  }

  Map<String, Object?> _schedule(Map<String, dynamic> body) {
    final name = _text(body['name'], max: 120, required: true);
    final type = body['type'];
    if (type is! String || !_types.contains(type)) {
      throw const FormatException('Invalid schedule type');
    }
    final days = body['weekdays'];
    if (days is! List ||
        days.isEmpty ||
        days.length > 7 ||
        days.any((day) => day is! int || day < 1 || day > 7) ||
        days.toSet().length != days.length) {
      throw const FormatException('Invalid schedule weekdays');
    }
    final start = _time(body['start_time']);
    final end = _time(body['end_time']);
    final overnight = body['ends_next_day'];
    if (overnight is! bool) {
      throw const FormatException('Invalid overnight flag');
    }
    final flexible = type == 'flexible' || type == 'open';
    final segments = _segments(body['segments'], type);
    final rotationWeeks = _rotationWeeks(body['rotation_weeks'], type);
    final firstStart =
        segments?.first['start_time'] as String? ??
        rotationWeeks?.first['start_time'] as String? ??
        start;
    final lastEnd =
        segments?.last['end_time'] as String? ??
        rotationWeeks?.first['end_time'] as String? ??
        end;
    final scheduleOvernight =
        segments?.last['ends_next_day'] as bool? ??
        rotationWeeks?.first['ends_next_day'] as bool? ??
        overnight;
    if ((firstStart == null) != (lastEnd == null) ||
        (!flexible &&
            type != 'split' &&
            type != 'rotating' &&
            firstStart == null) ||
        (flexible && overnight) ||
        (firstStart != null &&
            (scheduleOvernight
                ? lastEnd!.compareTo(firstStart) > 0
                : lastEnd!.compareTo(firstStart) <= 0))) {
      throw const FormatException('Invalid schedule time range');
    }
    final reason = _text(body['reason'], max: 500);
    final breakPolicy = body['break_policy'] ?? 'unpaid';
    if (breakPolicy is! String || !{'paid', 'unpaid'}.contains(breakPolicy)) {
      throw const FormatException('Invalid break policy');
    }
    final graceMinutes = body['grace_minutes'] ?? 0;
    if (graceMinutes is! int || graceMinutes < 0 || graceMinutes > 180) {
      throw const FormatException('Invalid grace period');
    }
    final breaks = _scheduledBreaks(body['breaks']);
    final requiredWorkMinutes = _requiredWorkMinutes(
      body['required_work_minutes'],
    );
    final beforeShiftGraceMinutes = _shiftEdgeGraceMinutes(
      body['before_shift_grace_minutes'],
    );
    final afterShiftGraceMinutes = _shiftEdgeGraceMinutes(
      body['after_shift_grace_minutes'],
    );
    final roundingIntervalMinutes = _roundingIntervalMinutes(
      body['rounding_interval_minutes'],
    );
    final roundingMode = _roundingMode(body['rounding_mode']);
    final minimumOvertimeMinutes = _minimumOvertimeMinutes(
      body['minimum_overtime_minutes'],
    );
    final overtimeFactors = normalizeOvertimeFactors(
      body['overtime_multipliers'],
    );
    return {
      'name': name,
      'type': type,
      'weekdays': days.cast<int>()..sort(),
      'start_time': firstStart,
      'end_time': lastEnd,
      'ends_next_day': scheduleOvernight,
      'break_policy': breakPolicy,
      'grace_minutes': graceMinutes,
      'before_shift_grace_minutes': beforeShiftGraceMinutes,
      'after_shift_grace_minutes': afterShiftGraceMinutes,
      'rounding_interval_minutes': roundingIntervalMinutes,
      'rounding_mode': roundingMode,
      // Preserve the dev60 request fingerprint when the minimum is disabled.
      if (minimumOvertimeMinutes > 0)
        'minimum_overtime_minutes': minimumOvertimeMinutes,
      if (overtimeFactors.isNotEmpty) 'overtime_multipliers': overtimeFactors,
      'reason': reason,
      ...?(segments == null ? null : {'segments': segments}),
      ...?(rotationWeeks == null ? null : {'rotation_weeks': rotationWeeks}),
      ...?(breaks == null ? null : {'breaks': breaks}),
      ...?(requiredWorkMinutes == null
          ? null
          : {'required_work_minutes': requiredWorkMinutes}),
    };
  }

  int? _requiredWorkMinutes(Object? value) {
    if (value == null) return null;
    if (value is! int || value < 1 || value > 1440) {
      throw const FormatException('Invalid required work duration');
    }
    return value;
  }

  int _shiftEdgeGraceMinutes(Object? value) {
    final minutes = value ?? 0;
    if (minutes is! int || minutes < 0 || minutes > 180) {
      throw const FormatException('Invalid before/after shift grace');
    }
    return minutes;
  }

  int _roundingIntervalMinutes(Object? value) {
    final minutes = value ?? 0;
    if (minutes is! int || !{0, 1, 5, 10, 15}.contains(minutes)) {
      throw const FormatException('Invalid work rounding interval');
    }
    return minutes;
  }

  String _roundingMode(Object? value) {
    final mode = value ?? 'nearest';
    if (mode is! String || !{'nearest', 'down', 'up'}.contains(mode)) {
      throw const FormatException('Invalid work rounding mode');
    }
    return mode;
  }

  int _minimumOvertimeMinutes(Object? value) {
    final minutes = value ?? 0;
    if (minutes is! int || minutes < 0 || minutes > 1440) {
      throw const FormatException('Invalid minimum overtime');
    }
    return minutes;
  }

  List<Map<String, Object?>>? _segments(Object? value, String type) {
    if (type != 'split') {
      if (value != null) {
        throw const FormatException('Unexpected schedule segments');
      }
      return null;
    }
    if (value is! List || value.length < 2 || value.length > 8) {
      throw const FormatException('Invalid split schedule segments');
    }
    final result = <Map<String, Object?>>[];
    var previousEnd = -1;
    for (var index = 0; index < value.length; index++) {
      final item = value[index];
      if (item is! Map) {
        throw const FormatException('Invalid split schedule segment');
      }
      final start = _time(item['start_time']);
      final end = _time(item['end_time']);
      final overnight = item['ends_next_day'];
      if (start == null || end == null || overnight is! bool) {
        throw const FormatException('Invalid split schedule segment');
      }
      if (index < value.length - 1 && overnight) {
        throw const FormatException(
          'Only the last split segment can be overnight',
        );
      }
      final startMinute = _minuteOfDay(start);
      final endMinute = _minuteOfDay(end) + (overnight ? 1440 : 0);
      if (endMinute <= startMinute || startMinute <= previousEnd) {
        throw const FormatException('Overlapping split schedule segments');
      }
      previousEnd = endMinute;
      result.add({
        'start_time': start,
        'end_time': end,
        'ends_next_day': overnight,
      });
    }
    return result;
  }

  int _minuteOfDay(String value) {
    final hour = int.parse(value.substring(0, 2));
    final minute = int.parse(value.substring(3, 5));
    return hour * 60 + minute;
  }

  List<Map<String, Object?>>? _scheduledBreaks(Object? value) {
    if (value == null) return null;
    if (value is! List || value.length > 8) {
      throw const FormatException('Invalid scheduled breaks');
    }
    final result = <Map<String, Object?>>[];
    var previousEnd = -1;
    for (final item in value) {
      if (item is! Map) {
        throw const FormatException('Invalid scheduled break');
      }
      final start = item['start_after_minutes'];
      final duration = item['duration_minutes'];
      if (start is! int ||
          start < 0 ||
          duration is! int ||
          duration < 1 ||
          duration > 480 ||
          start + duration > 1440 ||
          start < previousEnd) {
        throw const FormatException('Invalid scheduled break range');
      }
      previousEnd = start + duration;
      result.add({'start_after_minutes': start, 'duration_minutes': duration});
    }
    return result;
  }

  List<Map<String, Object?>>? _rotationWeeks(Object? value, String type) {
    if (type != 'rotating') {
      if (value != null) {
        throw const FormatException('Unexpected rotation weeks');
      }
      return null;
    }
    if (value is! List || value.length < 2 || value.length > 8) {
      throw const FormatException('Invalid rotation weeks');
    }
    final result = <Map<String, Object?>>[];
    final patterns = <String>{};
    for (final item in value) {
      if (item is! Map) {
        throw const FormatException('Invalid rotation week');
      }
      final start = _time(item['start_time']);
      final end = _time(item['end_time']);
      final overnight = item['ends_next_day'];
      if (start == null || end == null || overnight is! bool) {
        throw const FormatException('Invalid rotation week');
      }
      if (overnight ? end.compareTo(start) >= 0 : end.compareTo(start) <= 0) {
        throw const FormatException('Invalid rotation week time range');
      }
      patterns.add('$start/$end/$overnight');
      result.add({
        'start_time': start,
        'end_time': end,
        'ends_next_day': overnight,
      });
    }
    if (patterns.length < 2) {
      throw const FormatException('Rotation weeks must use different times');
    }
    return result;
  }

  String? _time(Object? value) {
    if (value == null || value == '') return null;
    if (value is! String ||
        !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(value)) {
      throw const FormatException('Invalid schedule time');
    }
    return value;
  }

  String _date(Object? value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const FormatException('Invalid effective date');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Invalid effective date');
    }
    return value;
  }

  String _text(Object? value, {int max = 500, bool required = false}) {
    if (value == null && !required) return '';
    if (value is! String ||
        value.contains('\u0000') ||
        value.runes.length > max ||
        (required && value.trim().isEmpty)) {
      throw const FormatException('Invalid schedule text');
    }
    return value.trim();
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 4096) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Invalid schedule request');
    }
    return body;
  }
}
