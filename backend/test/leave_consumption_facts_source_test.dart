import 'dart:io';

import 'package:test/test.dart';

String sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void expectSourceOrder(String source, List<String> markers) {
  var previous = -1;
  for (final marker in markers) {
    final next = source.indexOf(marker, previous + 1);
    expect(next, greaterThan(previous), reason: 'Expected source order: $marker');
    previous = next;
  }
}

void main() {
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();
  final leaves = File('lib/src/data/employee_leaves.dart').readAsStringSync();

  final preview = sourceSection(
    engine,
    'Future<Map<String, dynamic>> previewConsumptionWithinTransaction(',
    'String _consumptionDecimal(',
  );
  final decision = sourceSection(
    leaves,
    'Future<Map<String, dynamic>> decide({',
    'Future<void> _actor(',
  );

  group('T047 leave consumption facts source contract (NOT RUN)', () {
    test('request and approval reject unsupported partial-day payloads', () {
      final request = sourceSection(
        leaves,
        'Future<Map<String, dynamic>> request({',
        'Future<Map<String, dynamic>> decide({',
      );
      expect(request, contains("details.keys.any((key) => key != 'note')"));
      expect(
        request,
        contains("FormatException('Unsupported leave details')"),
      );
      expect(decision, contains("status == 'approved' &&"));
      expect(decision, contains("details.keys.any((key) => key != 'note')"));
      expect(
        decision,
        contains("FormatException('Unsupported leave details')"),
      );
    });

    test('approval previews facts in its transaction before status update', () {
      expect(decision, contains("permission: 'employee.manage'"));
      expect(
        decision,
        contains(
          "scopePermissions: ['employee.manage', 'employee.read_sensitive']",
        ),
      );
      expectSourceOrder(decision, [
        "rows.single[3] != 'pending'",
        "final consumptionPreview = status == 'approved'",
        'previewConsumptionWithinTransaction(',
        'UPDATE hr.employee_leave SET status=@status',
        "'consumption_preview': {",
        "'unit': consumptionPreview['unit']",
        "'quantity': consumptionPreview['quantity']",
      ]);
      expect(decision, contains('company: company,'));
      expect(decision, contains('employee: employee,'));
    });

    test('fact preview enforces company and branch scope and closed periods',
        () {
      expectSourceOrder(preview, [
        'await _authorizeEmployee(tx, company, employee, manage: true)',
        'await lockAttendanceCompany(tx, company)',
        'SELECT branch_id::text FROM hr.employee',
        'hr.attendance_period_is_open(',
        'FROM generate_series(',
        'if (attendanceOpen.single[0] != true)',
      ]);
      expect(preview, contains('company_id=CAST(@company AS uuid)'));
      expect(preview, contains('FOR SHARE'));
      expect(preview, contains("'branches': branch == null ? null : [branch]"));
      expect(preview, contains('throw const OperationConflict()'));
      expect(preview, contains('dayCount < 1 || dayCount > _maxDays'));
    });

    test('daily facts use effective policy, schedule, rest, and scoped holidays',
        () {
      expectSourceOrder(preview, [
        'final policies = await _policies(',
        'final history = await _readHistory(',
        'final schedules = await readScheduleTimelines(',
        'final holidays = await readScheduleHolidays(',
        'final policy = _policyAt(policies, date)',
        'final selected = await _resolveRule(',
        'final schedule = timeline?.onDay(date)',
        'final applicableHoliday = applicableHolidayOnDate(holiday)',
        'final scheduledWorkday = switch',
        'final chargeable = rule.basisKind',
        "dailyFacts.add({",
      ]);
      expect(preview, contains('employee: employee,'));
      expect(preview, contains("!{'applicable', 'not_applicable'}"));
      expect(preview, contains("rule.holidayTreatment == 'exclude_company_holidays'"));
      expect(preview, contains('!holidayRequiresWork(schedule, holiday)'));
      expect(preview, contains("schedule?['override_kind']"));
      expect(preview, contains("'policy_effective_from': policy.effectiveFrom"));
      expect(preview, contains("'rule_id': rule.id"));
      expect(preview, contains("'date': date"));
      expect(preview, contains("'scheduled_workday': scheduledWorkday"));
      expect(preview, contains("'holiday_applicable': applicableHoliday != null"));
    });

    test('unit conversion is exact and unresolved input fails closed', () {
      expect(preview, contains('if (policy == null) throw const LeaveBalanceUnresolved()'));
      expect(preview, contains('if (selected == null) throw const LeaveBalanceUnresolved()'));
      expect(preview, contains('unit != rule.unit'));
      expect(preview, contains("rule.basisKind == 'scheduled_work_day' && schedule == null"));
      expect(preview, contains('scheduledMinutes <= 0'));
      expect(preview, contains('BigInt.from(1000000)'));
      expect(preview, contains('numerator % BigInt.from(60) != BigInt.zero'));
      expect(preview, contains('quantityMicros = numerator ~/ BigInt.from(60)'));
      expect(preview, contains('Calendar-day hours need an explicit conversion policy'));
      expect(preview, contains("'quantity': _consumptionDecimal(totalMicros)"));
      expect(preview, contains("'daily_facts': dailyFacts"));
      expect(
        engine,
        contains("if (!RegExp(r'^\\d{4}-\\d{2}-\\d{2}\$').hasMatch(value))"),
      );
      expect(engine, contains('if (parsed == null || _dateKey(parsed) != value)'));
    });

    test('hours require valid shift duration and explicit split schedule minutes',
        () {
      final minutes = sourceSection(
        engine,
        'int? _consumptionScheduledMinutes(',
        'Future<Map<String, dynamic>> balance({',
      );
      expect(minutes, contains("schedule['required_work_minutes']"));
      expect(minutes, contains("schedule['segments'] != null"));
      expect(minutes, contains("schedule['type'] == 'rotating'"));
      expect(minutes, contains("schedule['ends_next_day'] == true"));
      expect(minutes, contains('startMinute >= 1440 || endMinute > 2880'));
      expect(minutes, contains("schedule['break_policy'] != 'paid'"));
    });
  });
}
