import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final request = File('lib/src/infrastructure/training_results_request.dart')
      .readAsStringSync();
  final schema = File('../db/migrations/117_training_catalog_sessions.sql')
      .readAsStringSync();

  group('F46 attendance PATCH request source coverage (NOT RUN)', () {
    test('creation retains the not-recorded initial state', () {
      final statuses = section(
        request,
        'static const _attendanceStatuses = {',
        'static const _completionStatuses = {',
      );
      expect(statuses, contains("'not_recorded'"));
      final create = section(
        request,
        'Map<String, dynamic> _parseCreate(',
        'Map<String, dynamic> _parseAttendance(',
      );
      expect(create, contains('_attendanceStatuses'));
      expect(create, isNot(contains("attendanceStatus == 'not_recorded'")));
    });

    test('PATCH rejects an unrecorded attendance before the database write', () {
      final dispatch = section(
        request,
        'final response = switch (change) {',
        '_ => throw const FormatException',
      );
      expect(dispatch, contains("'attendance' => await results.recordAttendance("));
      expect(
        dispatch.indexOf('fields: _parseAttendance(fields)'),
        greaterThan(dispatch.indexOf("'attendance' => await results.recordAttendance(")),
      );
      final attendance = section(
        request,
        'Map<String, dynamic> _parseAttendance(',
        'Map<String, dynamic> _parseFollowUp(',
      );
      expect(attendance, contains('_exactKeys(body, _attendanceFields)'));
      expect(attendance, contains('final attendanceStatus = _enum('));
      expect(attendance, contains("if (attendanceStatus == 'not_recorded')"));
      expect(attendance, contains("throw const FormatException('Attendance must be recorded')"));
      expect(attendance, contains("'attendance_status': attendanceStatus"));
      expect(
        request,
        contains("on FormatException {\n      jsonReply(request.response, 400, {'error': 'invalid_training_request'});")
      );
    });

    test('parser rejection matches the result event invariant', () {
      final eventGuard = section(
        schema,
        'CREATE FUNCTION hr.guard_training_event_fact()',
        'REVOKE ALL ON FUNCTION hr.guard_training_event_fact()',
      );
      expect(
        eventGuard,
        contains("NEW.event_type='attendance_recorded'\n        AND (result_attendance='not_recorded'"),
      );
      expect(eventGuard, contains("target_change_kind<>'attendance'"));
    });
  });
}
