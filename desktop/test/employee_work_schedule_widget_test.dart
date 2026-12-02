import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_work_schedule.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends SessionController {
  @override
  String? build() => 'schedule-test-session';
}

http.Response _json(Object value, int code) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة الاختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });
  const employee = EmployeeRecord(
    id: '10000000-0000-4000-a000-000000000001',
    employeeNo: 'EMP-000001',
    status: 'active',
    hireDate: '2020-03-04',
    version: 8,
    personal: {'name_en': 'Synthetic Employee'},
  );

  testWidgets('schedule shows attendance lock and saves after reopening', (
    tester,
  ) async {
    var getCount = 0;
    var postCount = 0;
    Map<String, dynamic>? submitted;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer schedule-test-session');
      if (request.method == 'GET') {
        getCount++;
        return _json({
          'changes': getCount == 1
              ? <Map<String, dynamic>>[]
              : [
                  {
                    'id': '20000000-0000-4000-a000-000000000010',
                    'effective_from': '2026-12-01',
                    'name': 'Synthetic night shift',
                    'type': 'night',
                    'weekdays': [1, 2, 3, 4, 5],
                    'start_time': '22:00',
                    'end_time': '06:00',
                    'ends_next_day': true,
                    'break_policy': 'paid',
                    'grace_minutes': 10,
                    'reason': 'Synthetic schedule update',
                    'created_at': '2026-11-30T09:00:00Z',
                  },
                ],
        }, 200);
      }
      expect(request.method, 'POST');
      expect(request.url.path, endsWith('/work-schedules'));
      expect(request.headers['if-match'], '8');
      expect(
        request.headers['x-operation-id'],
        matches(RegExp(r'^[0-9a-f-]{36}$')),
      );
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      postCount++;
      if (postCount == 1) {
        return _json({'error': 'attendance_period_closed'}, 409);
      }
      if (postCount == 2) {
        return _json({
          'error': 'work_schedule_overlap',
          'date': '2026-12-02',
          'start_time': '08:30',
          'end_time': '09:15',
        }, 409);
      }
      return _json({
        'change': {
          'id': '20000000-0000-4000-a000-000000000010',
          'effective_from': submitted!['effective_from'],
          'employee_version': 9,
        },
      }, 201);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1080, 980));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (_) => const EmployeeWorkScheduleDialog(
                    company: company,
                    employee: employee,
                    canManage: true,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(getCount, 1);

    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-name')),
      'Synthetic night shift',
    );
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-grace-minutes')),
      '10',
    );
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-start')),
      '22:00',
    );
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-end')),
      '06:00',
    );
    final overnightOption = find.byType(CheckboxListTile);
    await tester.ensureVisible(overnightOption);
    await tester.tap(overnightOption);
    final breakPolicy = find.byKey(
      const ValueKey('work-schedule-break-policy'),
    );
    await tester.ensureVisible(breakPolicy);
    await tester.tap(breakPolicy);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paid break').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-effective-date')),
      '2026-12-01',
    );
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-reason')),
      'Synthetic schedule update',
    );
    await tester.tap(find.text('Review change'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic night shift'), findsOneWidget);
    expect(find.textContaining('22:00 – 06:00 (+1)'), findsOneWidget);

    await tester.tap(find.text('Confirm schedule change'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'This schedule change affects a closed attendance period',
      ),
      findsOneWidget,
    );
    expect(getCount, 1);

    await tester.tap(find.text('Confirm schedule change'));
    await tester.pumpAndSettle();
    expect(find.textContaining('from 08:30 to 09:15'), findsOneWidget);
    await tester.tap(find.text('Confirm schedule change'));
    await tester.pumpAndSettle();
    expect(postCount, 3);
    expect(submitted?['name'], 'Synthetic night shift');
    expect(submitted?['weekdays'], [1, 2, 3, 4, 5]);
    expect(submitted?['ends_next_day'], isTrue);
    expect(submitted?['break_policy'], 'paid');
    expect(submitted?['grace_minutes'], 10);
    expect(submitted?['reason'], 'Synthetic schedule update');
    expect(getCount, 2);
    expect(find.text('Schedule change recorded'), findsOneWidget);
    expect(
      find.textContaining('Synthetic night shift · Night'),
      findsOneWidget,
    );
    expect(find.textContaining('Paid break'), findsOneWidget);
    expect(find.textContaining('Late grace: 10 minutes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('split schedule saves multiple non-overlapping work periods', (
    tester,
  ) async {
    Map<String, dynamic>? submitted;
    final client = MockClient((request) async {
      if (request.method == 'GET') return _json({'changes': []}, 200);
      expect(request.method, 'POST');
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      return _json({
        'change': {
          'id': '20000000-0000-4000-a000-000000000011',
          'effective_from': submitted!['effective_from'],
          'employee_version': 9,
        },
      }, 201);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1080, 980));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (_) => const EmployeeWorkScheduleDialog(
                    company: company,
                    employee: employee,
                    canManage: true,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-name')),
      'Synthetic split shift',
    );
    await tester.tap(find.byKey(const ValueKey('work-schedule-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Split').last);
    await tester.pumpAndSettle();

    final addBreakButton = find.byKey(
      const ValueKey('work-schedule-add-break'),
    );
    await tester.ensureVisible(addBreakButton);
    await tester.tap(addBreakButton);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-break-offset-0')),
      '120',
    );
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-break-duration-0')),
      '15',
    );
    final requiredHoursField = find.byKey(
      const ValueKey('work-schedule-required-hours'),
    );
    await tester.ensureVisible(requiredHoursField);
    await tester.enterText(requiredHoursField, '7.5');
    final beforeGraceField = find.byKey(
      const ValueKey('work-schedule-before-shift-grace'),
    );
    await tester.ensureVisible(beforeGraceField);
    await tester.enterText(beforeGraceField, '5');
    final afterGraceField = find.byKey(
      const ValueKey('work-schedule-after-shift-grace'),
    );
    await tester.ensureVisible(afterGraceField);
    await tester.enterText(afterGraceField, '15');
    final roundingInterval = find.byKey(
      const ValueKey('work-schedule-rounding-interval'),
    );
    await tester.ensureVisible(roundingInterval);
    await tester.tap(roundingInterval);
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 min').last);
    await tester.pumpAndSettle();
    final roundingMode = find.byKey(
      const ValueKey('work-schedule-rounding-mode'),
    );
    await tester.ensureVisible(roundingMode);
    await tester.tap(roundingMode);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nearest').last);
    await tester.pumpAndSettle();
    final minimumOvertime = find.byKey(
      const ValueKey('work-schedule-minimum-overtime'),
    );
    await tester.ensureVisible(minimumOvertime);
    await tester.enterText(minimumOvertime, '30');
    final workdayFactor = find.byKey(
      const ValueKey('work-schedule-overtime-factor-workday'),
    );
    await tester.ensureVisible(workdayFactor);
    await tester.enterText(workdayFactor, '١٫٣٣٣٣');

    await tester.tap(find.text('Review change'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Split · 09:00 – 12:00 · 13:00 – 18:00'),
      findsOneWidget,
    );
    expect(find.textContaining('After 120 min · 15 min long'), findsOneWidget);
    expect(find.text('7:30 h'), findsOneWidget);
    expect(find.text('5 / 15 min'), findsOneWidget);
    expect(find.text('15 min · Nearest'), findsOneWidget);
    expect(find.text('30 min'), findsOneWidget);
    expect(find.textContaining('Workday multiplier ×1.3333'), findsOneWidget);
    await tester.tap(find.text('Confirm schedule change'));
    await tester.pumpAndSettle();

    expect(submitted?['type'], 'split');
    expect(submitted?['start_time'], '09:00');
    expect(submitted?['end_time'], '18:00');
    expect(submitted?['segments'], [
      {'start_time': '09:00', 'end_time': '12:00', 'ends_next_day': false},
      {'start_time': '13:00', 'end_time': '18:00', 'ends_next_day': false},
    ]);
    expect(submitted?['breaks'], [
      {'start_after_minutes': 120, 'duration_minutes': 15},
    ]);
    expect(submitted?['required_work_minutes'], 450);
    expect(submitted?['before_shift_grace_minutes'], 5);
    expect(submitted?['after_shift_grace_minutes'], 15);
    expect(submitted?['rounding_interval_minutes'], 15);
    expect(submitted?['rounding_mode'], 'nearest');
    expect(submitted?['minimum_overtime_minutes'], 30);
    expect(submitted?['overtime_multipliers'], {
      'workday': '1.3333',
      'weekly_rest': '1',
      'company_holiday': '1',
    });
    expect(find.text('Schedule change recorded'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one-day rest saves the selected date and loads its history', (
    tester,
  ) async {
    Map<String, dynamic>? submitted;
    final client = MockClient((request) async {
      expect(request.url.path, endsWith('/work-schedules/one-day'));
      if (request.method == 'GET') {
        return _json({
          'changes': [if (submitted != null) submitted!],
        }, 200);
      }
      expect(request.method, 'POST');
      expect(request.headers['if-match'], '8');
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      return _json({'change': submitted}, 201);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(900, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeWorkScheduleDialog(
              company: company,
              employee: employee,
              canManage: true,
              oneDay: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('work-schedule-one-day-action')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set a rest day').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('work-schedule-name')), findsNothing);
    final date = find.byKey(const ValueKey('work-schedule-effective-date'));
    await tester.ensureVisible(date);
    await tester.enterText(date, '2028-01-15');
    await tester.tap(find.text('Review change'));
    await tester.pumpAndSettle();
    expect(find.text('2028-01-15'), findsOneWidget);
    await tester.tap(find.text('Confirm schedule change'));
    await tester.pumpAndSettle();
    expect(submitted, {
      'effective_from': '2028-01-15',
      'override_kind': 'rest',
      'reason': '',
    });
    expect(find.text('One-day schedule history'), findsOneWidget);
    expect(find.text('Set a rest day'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rotating schedule saves the weekly shift cycle', (tester) async {
    Map<String, dynamic>? submitted;
    final client = MockClient((request) async {
      if (request.method == 'GET') return _json({'changes': []}, 200);
      expect(request.method, 'POST');
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      return _json({
        'change': {
          'id': '20000000-0000-4000-a000-000000000011',
          'effective_from': submitted!['effective_from'],
          'employee_version': 9,
        },
      }, 201);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1080, 980));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (_) => const EmployeeWorkScheduleDialog(
                    company: company,
                    employee: employee,
                    canManage: true,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-name')),
      'Synthetic rotating shift',
    );
    await tester.tap(find.byKey(const ValueKey('work-schedule-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rotating').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Review change'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Rotating · Week 1: 09:00 – 17:00 · Week 2: 22:00 – 06:00 (+1)',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Confirm schedule change'));
    await tester.pumpAndSettle();

    expect(submitted?['type'], 'rotating');
    expect(submitted?['start_time'], '09:00');
    expect(submitted?['end_time'], '17:00');
    expect(submitted?['rotation_weeks'], [
      {'start_time': '09:00', 'end_time': '17:00', 'ends_next_day': false},
      {'start_time': '22:00', 'end_time': '06:00', 'ends_next_day': true},
    ]);
    expect(find.text('Schedule change recorded'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('assigns one reviewed schedule to a selected employee group', (
    tester,
  ) async {
    const groupEmployee = EmployeeRecord(
      id: '10000000-0000-4000-a000-000000000002',
      employeeNo: 'EMP-000002',
      status: 'active',
      hireDate: '2021-05-10',
      version: 3,
      personal: {'name_en': 'Synthetic Group Member'},
    );
    var postCount = 0;
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/work-schedules/assignments',
      );
      expect(request.headers['authorization'], 'Bearer schedule-test-session');
      expect(request.headers['if-match'], isNull);
      expect(
        request.headers['x-operation-id'],
        matches(RegExp(r'^[0-9a-f-]{36}$')),
      );
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['employee_ids'], [employee.id, groupEmployee.id]);
      expect(body['name'], 'Synthetic shared schedule');
      expect(body['effective_from'], isA<String>());
      postCount++;
      return _json({
        'assignment': {
          'assigned_count': 2,
          'changes': [
            {'employee_id': employee.id},
            {'employee_id': groupEmployee.id},
          ],
        },
      }, 201);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1080, 980));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (_) => EmployeeWorkScheduleDialog(
                    company: company,
                    employee: employee,
                    groupEmployees: const [employee, groupEmployee],
                    canManage: true,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 active employees'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-name')),
      'Synthetic shared schedule',
    );
    await tester.tap(find.text('Review change'));
    await tester.pumpAndSettle();
    expect(find.text('Review group assignment'), findsOneWidget);
    await tester.tap(find.text('Confirm schedule change'));
    await tester.pumpAndSettle();

    expect(postCount, 1);
    expect(
      find.text('The schedule was saved for 2 employees.'),
      findsOneWidget,
    );
    expect(find.text('Close'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
