import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/windows_file_dialog.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/attendance_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _AttendanceSession extends SessionController {
  @override
  String? build() => 'attendance-test-session';
}

class _SyntheticAttendanceImportFiles implements AttendanceImportFiles {
  const _SyntheticAttendanceImportFiles(this.file);

  final PickedAttendanceImport file;

  @override
  Future<PickedAttendanceImport?> pick() async => file;
}

const _syntheticHolidayCsv =
    'holiday_on,name_ar,name_en,source_reference,public_source_scope,public_date_status\n'
    '2032-08-05,,Synthetic imported reference,SYNTHETIC-SOURCE,other_official_source,unverified\n';

Map<String, dynamic> _companyHoliday({
  String id = 'synthetic-company-holiday',
  String date = '2032-08-05',
  String nameEn = 'Synthetic company holiday',
  String nameAr = 'عطلة شركة اصطناعية',
}) => {
  'id': id,
  'holiday_on': date,
  'name_ar': nameAr,
  'name_en': nameEn,
  'name_fr': 'Jour férié synthétique',
  'holiday_scope': 'company',
  'work_required': false,
};

const _correctionEmployeeId = '10000000-0000-4000-a000-000000000201';
const _correctionPunchId = '20000000-0000-4000-a000-000000000202';

Map<String, dynamic> _correctionEvent() => {
  'id': _correctionPunchId,
  'employee_id': _correctionEmployeeId,
  'employee_no': 'SAFE-ATT-001',
  'branch_id': null,
  'employee_branch_id': null,
  'device_branch_id': null,
  'occurred_at': '2026-12-02T08:00:00.000Z',
  'direction': 'in',
  'source': 'manual',
  'duplicate': false,
  'corrected': false,
  'assigned': false,
};

http.Response _attendanceJson(Object body, {int status = 200}) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, dynamic> _correctionQueueRow({
  required String id,
  required String previousDirection,
  required String proposedDirection,
  required bool canDecide,
  String status = 'pending',
}) => {
  'id': id,
  'punch_id': _correctionPunchId,
  'employee_id': _correctionEmployeeId,
  'employee_no': 'SAFE-ATT-001',
  'branch_id': null,
  'employee_branch_id': null,
  'device_branch_id': null,
  'previous_at': '2026-12-02T08:00:00.000Z',
  'proposed_at': '2026-12-02T08:05:00.000Z',
  'previous_direction': previousDirection,
  'proposed_direction': proposedDirection,
  'reason': 'Synthetic correction reason',
  'decision_reason': '',
  'status': status,
  'can_decide': canDecide,
};

MockClient _correctionFlowClient({
  required List<Map<String, dynamic>> Function() corrections,
  required List<Map<String, dynamic>> events,
  required Future<http.Response> Function(http.Request request)
  onCorrectionRequest,
  required Future<http.Response> Function(http.Request request)
  onCorrectionDecision,
}) => MockClient((request) async {
  expect(request.headers['authorization'], 'Bearer attendance-test-session');
  final path = request.url.path;
  if (path == '/v1/companies/company-id/employees') {
    return _attendanceJson({
      'employees': [
        {
          'id': _correctionEmployeeId,
          'employee_no': 'SAFE-ATT-001',
          'status': 'active',
          'hire_date': '2026-01-01',
          'version': 1,
          'branch_id': null,
          'organization_unit_id': null,
          'personal': {'name_en': 'Synthetic attendance employee'},
          'can_manage': true,
          'can_read_sensitive': true,
        },
      ],
      'branches': <Map<String, dynamic>>[],
      'organization_units': <Map<String, dynamic>>[],
      'can_manage': true,
      'can_read_sensitive': true,
    });
  }
  if (path == '/v1/companies/company-id/branches') {
    return _attendanceJson({
      'branches': <Map<String, dynamic>>[],
      'can_manage': true,
    });
  }
  if (path == '/v1/companies/company-id/attendance/devices') {
    return _attendanceJson({'devices': <Map<String, dynamic>>[]});
  }
  if (path == '/v1/companies/company-id/attendance/holidays') {
    return _attendanceJson({'holidays': <Map<String, dynamic>>[]});
  }
  if (path == '/v1/companies/company-id/attendance/night-window') {
    return _attendanceJson({'night_windows': <Map<String, dynamic>>[]});
  }
  if (path == '/v1/companies/company-id/attendance/punches') {
    return _attendanceJson({
      'events': events,
      'limit': 10000,
      'offset': 0,
      'has_more': false,
      'next_offset': null,
    });
  }
  if (path == '/v1/companies/company-id/attendance/corrections') {
    if (request.method == 'POST') return onCorrectionRequest(request);
    final rows = corrections();
    return _attendanceJson({
      'corrections': rows,
      'branch_id': null,
      'page': 1,
      'page_size': 50,
      'total': rows.length,
      'total_pages': rows.isEmpty ? 0 : 1,
    });
  }
  if (path.endsWith('/attendance/corrections/decision')) {
    return onCorrectionDecision(request);
  }
  if (path == '/v1/companies/company-id/attendance/unmapped') {
    return _attendanceJson({
      'events': <Map<String, dynamic>>[],
      'branch_id': null,
      'page': 1,
      'page_size': 50,
      'total': 0,
      'total_pages': 0,
    });
  }
  if (path == '/v1/companies/company-id/attendance/periods') {
    return _attendanceJson({'periods': <Map<String, dynamic>>[]});
  }
  fail('Unexpected attendance test request: ${request.method} $path');
});

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  Future<void> pumpAttendanceLocale(
    WidgetTester tester,
    http.Client client,
    Locale locale, {
    AttendanceImportFiles? importFiles,
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_AttendanceSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          if (importFiles != null)
            attendanceImportFilesProvider.overrideWithValue(importFiles),
        ],
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const AttendancePage(company: company),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  MockClient holidayPageClient({
    required bool canManage,
    required List<Map<String, dynamic>> Function() holidays,
    bool canReadSensitive = true,
    bool includeRuleBranch = false,
    List<Map<String, dynamic>> directoryEmployees = const [],
    List<Map<String, dynamic>> directoryBranches = const [],
    List<Map<String, dynamic>> branchDirectory = const [],
    List<Map<String, dynamic>> employmentTypes = const [],
    int employmentTypesStatus = 200,
    void Function(http.Request request)? onHolidayRead,
    Future<http.Response> Function(http.Request request)? onHolidayReadResponse,
    void Function(http.Request request)? onEmploymentTypesRead,
    Future<http.Response> Function(http.Request request)?
    onEmploymentTypesReadResponse,
    Future<http.Response> Function(http.Request request)? onCreate,
    Future<http.Response> Function(http.Request request)? onArchive,
    Future<http.Response> Function(http.Request request)? onImport,
    Future<http.Response> Function(http.Request request)? onRuleCreate,
  }) => MockClient((request) async {
    expect(request.headers['authorization'], 'Bearer attendance-test-session');
    final path = request.url.path;
    if (path == '/v1/companies/company-id/employees') {
      return _attendanceJson({
        'employees': directoryEmployees,
        'branches': directoryBranches,
        'organization_units': <Map<String, dynamic>>[],
        'can_manage': canManage,
        'can_read_sensitive': canReadSensitive,
      });
    }
    if (path == '/v1/companies/company-id/branches') {
      return _attendanceJson({
        'branches': branchDirectory.isNotEmpty
            ? branchDirectory
            : includeRuleBranch
            ? [
                {
                  'id': 'synthetic-rule-branch',
                  'code': 'SYN-01',
                  'name_ar': 'فرع اصطناعي',
                  'name_en': 'Synthetic branch',
                  'name_fr': 'Succursale synthétique',
                  'version': 1,
                  'archived': false,
                  'can_read_attendance': true,
                  'can_manage_attendance': true,
                  'can_manage_employees': true,
                  'can_read_sensitive': true,
                },
              ]
            : <Map<String, dynamic>>[],
        'can_manage': canManage,
      });
    }
    if (path == '/v1/companies/company-id/attendance/devices') {
      return _attendanceJson({'devices': <Map<String, dynamic>>[]});
    }
    if (path == '/v1/companies/company-id/employment-types') {
      onEmploymentTypesRead?.call(request);
      if (onEmploymentTypesReadResponse != null) {
        return onEmploymentTypesReadResponse(request);
      }
      return _attendanceJson({
        'employment_types': employmentTypes,
        'can_manage': canManage,
      }, status: employmentTypesStatus);
    }
    if (path == '/v1/companies/company-id/attendance/holidays') {
      if (request.method == 'POST') {
        if (onCreate == null) fail('Unexpected holiday create request');
        return onCreate!(request);
      }
      onHolidayRead?.call(request);
      if (onHolidayReadResponse != null) {
        return onHolidayReadResponse(request);
      }
      return _attendanceJson({'holidays': holidays()});
    }
    if (path.endsWith('/applicability-rules') && request.method == 'POST') {
      if (onRuleCreate == null) fail('Unexpected holiday rule create request');
      return onRuleCreate!(request);
    }
    if (path ==
        '/v1/companies/company-id/attendance/holidays/calendar-import') {
      if (onImport == null) fail('Unexpected holiday import request');
      return onImport!(request);
    }
    if (path.startsWith('/v1/companies/company-id/attendance/holidays/') &&
        path.endsWith('/archive')) {
      if (onArchive == null) fail('Unexpected holiday archive request');
      return onArchive!(request);
    }
    if (path == '/v1/companies/company-id/attendance/night-window') {
      return _attendanceJson({'night_windows': <Map<String, dynamic>>[]});
    }
    if (path == '/v1/companies/company-id/attendance/punches') {
      return _attendanceJson({
        'events': <Map<String, dynamic>>[],
        'limit': 10000,
        'offset': 0,
        'has_more': false,
        'next_offset': null,
      });
    }
    if (path == '/v1/companies/company-id/attendance/corrections') {
      return _attendanceJson({
        'corrections': <Map<String, dynamic>>[],
        'branch_id': null,
        'page': 1,
        'page_size': 50,
        'total': 0,
        'total_pages': 0,
      });
    }
    if (path == '/v1/companies/company-id/attendance/unmapped') {
      return _attendanceJson({
        'events': <Map<String, dynamic>>[],
        'branch_id': null,
        'page': 1,
        'page_size': 50,
        'total': 0,
        'total_pages': 0,
      });
    }
    if (path == '/v1/companies/company-id/attendance/periods') {
      return _attendanceJson({'periods': <Map<String, dynamic>>[]});
    }
    fail('Unexpected holiday test request: ${request.method} $path');
  });

  Future<void> pumpHolidayPage(
    WidgetTester tester,
    http.Client client, {
    Locale locale = const Locale('en'),
    AttendanceImportFiles? importFiles,
  }) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await pumpAttendanceLocale(
      tester,
      client,
      locale,
      importFiles: importFiles,
    );
  }

  Future<void> openCorrectionDialog(WidgetTester tester) async {
    final action = find.byTooltip('Request correction');
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
  }

  testWidgets('correction directions use localized labels and hide denied actions', (
    tester,
  ) async {
    final rows = [
      _correctionQueueRow(
        id: '30000000-0000-4000-a000-000000000203',
        previousDirection: 'in',
        proposedDirection: 'break_start',
        canDecide: false,
      ),
    ];
    final events = [_correctionEvent()];
    final cases = <(Locale, String, String)>[
      (const Locale('en'), 'In', 'Break start'),
      (const Locale('fr'), 'Entrée', 'Début de pause'),
      (const Locale('ar'), 'دخول', 'بدء استراحة'),
    ];

    for (final (locale, previous, proposed) in cases) {
      final client = _correctionFlowClient(
        corrections: () => rows,
        events: events,
        onCorrectionRequest: (_) async => _attendanceJson({}),
        onCorrectionDecision: (_) async => _attendanceJson({}),
      );
      addTearDown(client.close);
      await pumpAttendanceLocale(tester, client, locale);

      expect(find.textContaining('$previous →'), findsOneWidget);
      expect(find.textContaining(proposed), findsOneWidget);
      expect(find.textContaining('break_start'), findsNothing);
      expect(find.byTooltip('Approve'), findsNothing);
      expect(find.byTooltip('Reject'), findsNothing);

      await openCorrectionDialog(tester);
      await tester.tap(find.byKey(const ValueKey('attendance-correction-direction')));
      await tester.pumpAndSettle();
      expect(find.text(proposed).last, findsOneWidget);
      expect(find.text('break_start'), findsNothing);
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      await tester.tap(find.text(locale.languageCode == 'fr' ? 'Annuler' : locale.languageCode == 'ar' ? 'إلغاء' : 'Cancel'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('submits correction with operation header and preserves original row', (
    tester,
  ) async {
    http.Request? submittedRequest;
    final client = _correctionFlowClient(
      corrections: () => const [],
      events: [_correctionEvent()],
      onCorrectionRequest: (request) async {
        submittedRequest = request;
        return _attendanceJson({'correction': <String, dynamic>{}}, status: 201);
      },
      onCorrectionDecision: (_) async => _attendanceJson({}),
    );
    addTearDown(client.close);
    await pumpAttendanceLocale(tester, client, const Locale('en'));
    await openCorrectionDialog(tester);

    await tester.enterText(
      find.byKey(const ValueKey('attendance-correction-timestamp')),
      '2026-12-02T08:15:00+00:00',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-correction-direction')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Break start').last);
    await tester.enterText(
      find.byKey(const ValueKey('attendance-correction-reason')),
      'Synthetic correction reason',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-correction-submit')));
    await tester.pumpAndSettle();

    final request = submittedRequest!;
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    expect(request.method, 'POST');
    expect(request.url.path, '/v1/companies/company-id/attendance/corrections');
    expect(request.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(body['punch_id'], _correctionPunchId);
    expect(body['proposed_at'], '2026-12-02T08:15:00.000Z');
    expect(body['proposed_direction'], 'break_start');
    expect(body['reason'], 'Synthetic correction reason');
    expect(find.textContaining('original movement is preserved'), findsOneWidget);
    expect(find.textContaining('SAFE-ATT-001 · In'), findsOneWidget);
  });

  testWidgets('approves and rejects only decidable corrections; conflicts are generic', (
    tester,
  ) async {
    final rows = <Map<String, dynamic>>[
      _correctionQueueRow(
        id: '30000000-0000-4000-a000-000000000203',
        previousDirection: 'in',
        proposedDirection: 'out',
        canDecide: true,
      ),
      _correctionQueueRow(
        id: '40000000-0000-4000-a000-000000000204',
        previousDirection: 'out',
        proposedDirection: 'in',
        canDecide: true,
      ),
      _correctionQueueRow(
        id: '50000000-0000-4000-a000-000000000205',
        previousDirection: 'in',
        proposedDirection: 'break_end',
        canDecide: false,
      ),
    ];
    final decisions = <Map<String, dynamic>>[];
    final client = _correctionFlowClient(
      corrections: () => rows,
      events: [_correctionEvent()],
      onCorrectionRequest: (_) async => _attendanceJson({}),
      onCorrectionDecision: (request) async {
        decisions.add(request);
        return _attendanceJson({'error': 'conflict', 'details': 'PRIVATE_MARKER'}, status: 409);
      },
    );
    addTearDown(client.close);
    await pumpAttendanceLocale(tester, client, const Locale('en'));

    final approve = find.byTooltip('Approve');
    final reject = find.byTooltip('Reject');
    expect(approve, findsNWidgets(2));
    expect(reject, findsNWidgets(2));
    await tester.ensureVisible(approve.first);
    await tester.tap(approve.first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Synthetic approval reason');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(decisions, hasLength(1));
    final request = decisions.single;
    expect(request.url.path, contains('/attendance/corrections/'));
    expect(request.url.path, endsWith('/decision'));
    expect(request.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(jsonDecode(request.body), {
      'decision': 'approved',
      'reason': 'Synthetic approval reason',
    });
    expect(find.textContaining('conflicts with current records'), findsOneWidget);
    expect(find.textContaining('PRIVATE_MARKER'), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Reject').first);
    await tester.tap(find.byTooltip('Reject').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Synthetic rejection reason');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(decisions, hasLength(2));
    expect(jsonDecode(decisions.last.body), {
      'decision': 'rejected',
      'reason': 'Synthetic rejection reason',
    });
    expect(find.textContaining('PRIVATE_MARKER'), findsNothing);
  });

  testWidgets('request conflict shows generic localized feedback', (tester) async {
    final client = _correctionFlowClient(
      corrections: () => const [],
      events: [_correctionEvent()],
      onCorrectionRequest: (_) async => _attendanceJson(
        {'error': 'conflict', 'details': 'PRIVATE_MARKER'},
        status: 409,
      ),
      onCorrectionDecision: (_) async => _attendanceJson({}),
    );
    addTearDown(client.close);
    await pumpAttendanceLocale(tester, client, const Locale('fr'));
    await openCorrectionDialog(tester);
    await tester.enterText(
      find.byKey(const ValueKey('attendance-correction-reason')),
      'Motif synthétique',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-correction-submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('en conflit avec les dossiers actuels'), findsOneWidget);
    expect(find.textContaining('PRIVATE_MARKER'), findsNothing);
  });

  testWidgets('submits weekly-rest work hours for separate review', (
    tester,
  ) async {
    Map<String, dynamic>? overtimeRequest;
    Map<String, dynamic>? submittedOvertime;
    final nightWindows = <Map<String, dynamic>>[];
    var holidayReviewed = false;
    Map<String, dynamic>? holidayReviewBody;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer attendance-test-session',
      );
      if (request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': 'employee-id',
                'employee_no': 'SYNTH-001',
                'status': 'active',
                'hire_date': '2026-01-01',
                'version': 1,
                'personal': {'name_ar': 'موظف اصطناعي'},
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/attendance/corrections') {
        return http.Response(
          jsonEncode({'corrections': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/v1/companies/company-id/attendance/overtime') {
        if (request.method == 'GET') {
          expect(
            request.url.queryParameters.keys,
            containsAll(['employee', 'from', 'to']),
          );
          return http.Response(
            jsonEncode({
              'requests': overtimeRequest == null ? [] : [overtimeRequest],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        submittedOvertime = jsonDecode(request.body) as Map<String, dynamic>;
        overtimeRequest = {
          'id': 'overtime-request-id',
          'employee_id': 'employee-id',
          'employee_no': 'SYNTH-001',
          'work_date': '2026-11-29',
          'potential_minutes': 10,
          'requested_minutes': submittedOvertime!['requested_minutes'],
          'reason': submittedOvertime!['reason'],
          'requested_by': 'requester-id',
          'created_at': '2026-12-01T12:00:00.000Z',
          'status': 'pending',
          'approved_minutes': null,
          'decision_reason': null,
          'decided_by': null,
          'decided_at': null,
          'can_decide': false,
          'can_request': false,
        };
        return http.Response(
          jsonEncode({
            'request': {'id': 'overtime-request-id'},
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/v1/companies/company-id/attendance/reports') {
        if (!request.url.queryParameters.containsKey('employee')) {
          expect(
            request.url.queryParameters.keys,
            containsAll(['from', 'to', 'page', 'page_size']),
          );
          return http.Response(
            jsonEncode({
              'report': {
                'from': '2026-11-01',
                'to': '2026-11-30',
                'timezone': 'Asia/Beirut',
                'branch_id': null,
                'page': 1,
                'page_size': 25,
                'total_employees': 1,
                'total_pages': 1,
                'employees': [
                  {
                    'employee_id': 'employee-id',
                    'employee_no': 'SYNTH-001',
                    'branch_id': null,
                    'branch_code': null,
                    'totals': {
                      'worked_minutes': 120,
                      'late_minutes': 0,
                      'overtime_reviewable_minutes': 120,
                      'unjustified_absence_days': 0,
                    },
                  },
                ],
                'page_totals': {'worked_minutes': 120},
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(
          request.url.queryParameters.keys,
          containsAll(['employee', 'from', 'to']),
        );
        return http.Response(
          jsonEncode({
            'report': {
              'employee_id': 'employee-id',
              'employee_no': 'SYNTH-001',
              'from': '2026-11-01',
              'to': '2026-11-30',
              'timezone': 'Asia/Beirut',
              'days': [
                {
                  'date': '2026-11-29',
                  'status': 'day_off',
                  'schedule_name': null,
                  'start_time': null,
                  'end_time': null,
                  'ends_next_day': false,
                  'event_count': 2,
                  'worked_minutes': 120,
                  'late_minutes': 5,
                  'left_early_minutes': 0,
                  'overtime_before_minutes': 0,
                  'overtime_after_minutes': 0,
                  'overtime_reviewable_minutes': 120,
                  'day_off_work_minutes': 120,
                  'company_holiday_work_minutes': 0,
                  'missing_punches': 0,
                  'duplicate_count': 0,
                  'invalid_count': 0,
                  'first_in_local': '09:05',
                  'last_out_local': '17:05',
                },
              ],
              'totals': {
                'worked_minutes': 120,
                'late_minutes': 5,
                'left_early_minutes': 0,
                'overtime_before_minutes': 0,
                'overtime_after_minutes': 0,
                'overtime_reviewable_minutes': 120,
                'day_off_work_minutes': 120,
                'company_holiday_work_minutes': 0,
                'missing_punches': 0,
                'duplicate_count': 0,
                'invalid_count': 0,
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/v1/companies/company-id/attendance/unmapped') {
        return http.Response(
          jsonEncode({'events': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/v1/companies/company-id/attendance/periods') {
        return http.Response(
          jsonEncode({'periods': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/v1/companies/company-id/attendance/devices') {
        return http.Response(
          jsonEncode({
            'devices': [
              {
                'id': 'device-id',
                'name': 'Synthetic clock',
                'manufacturer': 'zkteco',
                'model': 'Synthetic model',
                'serial_number': 'SYNTH-DEVICE',
                'host': '192.168.20.40',
                'port': 4370,
                'branch_id': null,
                'archived': false,
                'automatic_sync': false,
                'last_sync_at': null,
                'connection_timeout_ms': 3000,
                'connection_status': 'not_tested',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/attendance/devices/device-id/mappings') {
        return http.Response(
          jsonEncode({'mappings': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/attendance/devices/device-id/logs') {
        return http.Response(
          jsonEncode({
            'logs': [
              {
                'id': 'device-log-id',
                'device_id': 'device-id',
                'operation': 'manual_import',
                'outcome': 'success',
                'records_seen': 4,
                'records_imported': 4,
                'records_duplicates': 2,
                'records_unmapped': 2,
                'error_code': '',
                'format': 'csv',
                'created_at': '2026-12-01T11:20:00.000Z',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/attendance/night-window') {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({'night_windows': nightWindows}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        final requestBody = jsonDecode(request.body) as Map<String, dynamic>;
        final window = {
          'effective_from': requestBody['effective_from'],
          'start_time': requestBody['start_time'],
          'end_time': requestBody['end_time'],
          'timezone': 'Asia/Beirut',
          'created_at': '2026-12-01T12:00:00.000Z',
        };
        nightWindows.insert(0, window);
        return http.Response(
          jsonEncode({'night_window': window}),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/v1/companies/company-id/attendance/holidays') {
        return http.Response(
          jsonEncode({
            'holidays': [
              {
                'id': 'holiday-id',
                'holiday_on': '2026-12-25',
                'name_ar': 'عطلة اختبارية',
                'name_en': 'Synthetic company holiday',
                'name_fr': 'Jour férié synthétique',
                'work_required': false,
                'holiday_scope': 'company',
              },
              {
                'id': 'public-holiday-id',
                'holiday_on': '2026-12-26',
                'name_en': 'Synthetic public holiday reference',
                'holiday_scope': 'public_reference',
                'source_reference': 'Synthetic official source citation',
                'public_source_scope': 'prime_minister_memo',
                'public_date_status': 'confirmed',
                'work_required': false,
                'applicability_status': holidayReviewed
                    ? 'applicable'
                    : 'review_required',
                'applicability_review_reason': holidayReviewed
                    ? 'Synthetic reviewer rationale'
                    : null,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/attendance/holidays/public-holiday-id/applicability') {
        holidayReviewBody = jsonDecode(request.body) as Map<String, dynamic>;
        holidayReviewed = true;
        return http.Response(
          jsonEncode({
            'review': {
              'holiday_id': 'public-holiday-id',
              'applicability_status': holidayReviewBody!['applicability'],
              'work_required': holidayReviewBody!['work_required'],
            },
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.url.path, '/v1/companies/company-id/attendance/punches');
      expect(request.url.queryParameters.keys, containsAll(['from', 'to']));
      return http.Response(
        jsonEncode({
          'events': [
            {
              'id': 'event-1',
              'employee_id': 'employee-id',
              'employee_no': 'SYNTH-001',
              'employee_code': null,
              'occurred_at': '2026-11-30T06:00:00.000Z',
              'direction': 'in',
              'source': 'csv',
              'duplicate': true,
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    tester.view.physicalSize = const Size(1120, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_AttendanceSession.new),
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
          home: const AttendancePage(company: company),
        ),
      ),
    );
    expect(find.text('Loading attendance…'), findsOneWidget);
    await tester.pumpAndSettle();

    expect(find.text('Attendance'), findsOneWidget);
    expect(find.text('SYNTH-001 · In'), findsOneWidget);
    expect(find.text('Synthetic clock'), findsOneWidget);
    expect(find.textContaining('Not tested'), findsOneWidget);
    expect(find.text('2026-12-25 · Synthetic company holiday'), findsOneWidget);
    expect(
      find.text('2026-12-26 · Synthetic public holiday reference'),
      findsOneWidget,
    );
    expect(find.textContaining('Company review required'), findsOneWidget);
    expect(find.text('Night-work window'), findsOneWidget);
    expect(find.textContaining('No window is configured'), findsOneWidget);
    expect(find.text('Duplicate'), findsOneWidget);
    expect(find.text('1'), findsNWidgets(2));

    final bundledCalendarButton = find.byKey(
      const ValueKey('attendance-holiday-bundled-2026'),
    );
    await tester.ensureVisible(bundledCalendarButton);
    await tester.tap(bundledCalendarButton);
    await tester.pumpAndSettle();
    expect(find.text('Review holiday calendar'), findsOneWidget);
    expect(
      find.textContaining('official_public_holidays_2026.csv'),
      findsOneWidget,
    );
    expect(find.textContaining('References: 24'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final holidayReviewButton = find.byKey(
      const ValueKey('attendance-holiday-review-public-holiday-id'),
    );
    await tester.ensureVisible(holidayReviewButton);
    await tester.tap(holidayReviewButton);
    await tester.pumpAndSettle();
    expect(find.text('Review holiday applicability'), findsOneWidget);
    expect(
      find.textContaining('No legal premium is calculated'),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('attendance-holiday-applicability')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Applicable to this company').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-review-reason')),
      'Synthetic employer applicability review',
    );
    await tester.tap(
      find.byKey(const ValueKey('attendance-holiday-review-submit')),
    );
    await tester.pumpAndSettle();
    expect(holidayReviewBody, {
      'applicability': 'applicable',
      'work_required': false,
      'reason': 'Synthetic employer applicability review',
    });
    expect(find.textContaining('Applicable to company'), findsOneWidget);

    final deviceTile = find.byKey(
      const ValueKey('attendance-device-device-id'),
    );
    await tester.ensureVisible(deviceTile);
    await tester.tap(deviceTile);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('attendance-device-import-device-id')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('attendance-device-settings-device-id')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('attendance-device-test-device-id')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('attendance-device-last-sync-device-id')),
      findsOneWidget,
    );
    expect(find.text('No successful import or sync yet.'), findsOneWidget);
    expect(find.text('Manual file import · Success'), findsOneWidget);
    expect(find.textContaining('Seen 4 · imported 4'), findsOneWidget);

    final nightWindowButton = find.byKey(
      const ValueKey('attendance-night-window-add'),
    );
    await tester.ensureVisible(nightWindowButton);
    await tester.tap(find.byKey(const ValueKey('attendance-night-window-add')));
    await tester.pumpAndSettle();
    expect(find.text('Configure night-work window'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('attendance-night-window-save')),
    );
    await tester.pumpAndSettle();
    expect(nightWindows.single['start_time'], '22:00');
    expect(nightWindows.single['end_time'], '06:00');
    expect(find.text('22:00–06:00'), findsOneWidget);

    final calculateReportButton = find.text('Calculate report');
    await tester.ensureVisible(calculateReportButton);
    await tester.tap(calculateReportButton);
    await tester.pumpAndSettle();

    expect(
      find.text('SYNTH-001 · 2026-11-01 — 2026-11-30 · Beirut local time'),
      findsOneWidget,
    );
    expect(find.text('2:00'), findsWidgets);
    expect(find.text('Day off'), findsOneWidget);
    expect(find.text('In 09:05'), findsOneWidget);

    final requestButton = find.text('Request hours review');
    await tester.ensureVisible(requestButton);
    await tester.tap(requestButton);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('overtime-request-submit')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('overtime-request-reason')),
      'Synthetic staffing request',
    );
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('overtime-request-submit')),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const ValueKey('overtime-request-submit')));
    await tester.pumpAndSettle();

    expect(submittedOvertime, {
      'employee_id': 'employee-id',
      'work_date': '2026-11-29',
      'requested_minutes': 120,
      'reason': 'Synthetic staffing request',
    });
    expect(find.textContaining('Awaiting hours review'), findsOneWidget);

    final calculateCompanyReportButton = find.text('Calculate company report');
    await tester.ensureVisible(calculateCompanyReportButton);
    await tester.tap(calculateCompanyReportButton);
    await tester.pumpAndSettle();
    expect(
      find.text('Employees: 1 · Page 1 of 1 · Page work: 120 minutes'),
      findsOneWidget,
    );
    expect(find.text('SYNTH-001 · No branch'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch attendance queues stay filtered and fail closed', (
    tester,
  ) async {
    const branchA = 'branch-a';
    const branchB = 'branch-b';
    var failBranchBQueues = false;
    var holdBranchAQueues = false;
    var emptyBranchAQueues = false;
    final pendingBranchAQueues = <String, Completer<http.Response>>{};
    final queueReads = <(String path, String? branch)>[];
    final reportReads = <String?>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': 'employee-a',
                'employee_no': 'SYNTH-A',
                'status': 'active',
                'hire_date': '2026-01-01',
                'version': 1,
                'branch_id': branchA,
                'can_manage': true,
                'can_read_sensitive': true,
                'personal': {'name_ar': 'موظف فرع ألف'},
              },
              {
                'id': 'employee-b',
                'employee_no': 'SYNTH-B',
                'status': 'active',
                'hire_date': '2026-01-01',
                'version': 1,
                'branch_id': branchB,
                'can_manage': true,
                'can_read_sensitive': true,
                'personal': {'name_ar': 'موظف فرع باء'},
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': false,
            'can_read_sensitive': false,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/v1/companies/company-id/branches') {
        return http.Response(
          jsonEncode({
            'branches': [
              {
                'id': branchA,
                'company_id': 'company-id',
                'code': 'AA-01',
                'name_ar': 'فرع ألف',
                'name_en': 'Alpha branch',
                'name_fr': 'Branche Alpha',
                'version': 1,
                'archived': false,
                'can_read_attendance': true,
                'can_manage_attendance': true,
              },
              {
                'id': branchB,
                'company_id': 'company-id',
                'code': 'AB-01',
                'name_ar': 'فرع باء',
                'name_en': 'Beta branch',
                'name_fr': 'Branche Beta',
                'version': 1,
                'archived': false,
                'can_read_attendance': true,
                'can_manage_attendance': true,
              },
              {
                'id': 'branch-hidden',
                'company_id': 'company-id',
                'code': 'AX-99',
                'name_ar': 'فرع غير متاح',
                'name_en': 'Hidden branch',
                'name_fr': 'Branche masquée',
                'version': 1,
                'archived': false,
                'can_read_attendance': false,
                'can_manage_attendance': false,
              },
            ],
            'can_manage': false,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/v1/companies/company-id/attendance/devices') {
        return http.Response(
          jsonEncode({'devices': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/attendance/unmapped') ||
          path.endsWith('/attendance/corrections')) {
        final branch = request.url.queryParameters['branch_id'];
        queueReads.add((path, branch));
        if (holdBranchAQueues && branch == branchA) {
          final pending = Completer<http.Response>();
          pendingBranchAQueues[path] = pending;
          return pending.future;
        }
        if (failBranchBQueues && branch == branchB) {
          return http.Response(
            jsonEncode({'error': 'forbidden'}),
            403,
            headers: {'content-type': 'application/json'},
          );
        }
        final unmapped = path.endsWith('/attendance/unmapped');
        final empty = emptyBranchAQueues && branch == branchA;
        return http.Response(
          jsonEncode({
            if (unmapped)
              'events': empty ? [] : [
                {
                  'id': 'event-$branch',
                  'employee_id': null,
                  'employee_no': null,
                  'employee_code': 'QUEUE-${branch?.toUpperCase()}',
                  'branch_id': branch,
                  'employee_branch_id': null,
                  'device_id': 'device-$branch',
                  'source': 'device',
                  'occurred_at': '2026-12-01T09:00:00.000Z',
                  'direction': 'in',
                  'can_assign': false,
                }
              ]
            else
              'corrections': empty ? [] : [
                {
                  'id': 'correction-$branch',
                  'employee_id': 'employee-$branch',
                  'employee_no': 'CORR-${branch?.toUpperCase()}',
                  'employee_name': 'Synthetic correction employee',
                  'previous_at': '2026-12-01T08:55:00.000Z',
                  'proposed_at': '2026-12-01T09:00:00.000Z',
                  'previous_direction': 'in',
                  'proposed_direction': 'in',
                  'reason': 'Synthetic correction reason',
                  'status': 'pending',
                  'can_decide': false,
                }
              ],
            'branch_id': branch,
            'page': request.url.queryParameters['page'] == '2' ? 2 : 1,
            'page_size': 50,
            'total': empty ? 0 : 51,
            'total_pages': empty ? 0 : 2,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/v1/companies/company-id/attendance/punches') {
        return http.Response(
          jsonEncode({'events': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/v1/companies/company-id/attendance/overtime') {
        return http.Response(
          jsonEncode({'requests': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/v1/companies/company-id/attendance/reports') {
        final branch = request.url.queryParameters['branch_id'];
        reportReads.add(branch);
        return http.Response(
          jsonEncode({
            'report': {
              'from': '2026-11-01',
              'to': '2026-11-30',
              'timezone': 'Asia/Beirut',
              'branch_id': branch,
              'page': 1,
              'page_size': 25,
              'total_employees': 0,
              'total_pages': 0,
              'employees': [],
              'page_totals': {'worked_minutes': 0},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode({'error': 'forbidden'}),
        403,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    tester.view.physicalSize = const Size(1120, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_AttendanceSession.new),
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
          home: const AttendancePage(company: company),
        ),
      ),
    );
    expect(find.text('Loading attendance…'), findsOneWidget);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('attendance-unmapped-branch')), findsOneWidget);
    expect(find.byKey(const ValueKey('attendance-corrections-branch')), findsOneWidget);
    expect(find.byKey(const ValueKey('attendance-company-report-branch')), findsOneWidget);
    expect(find.text('QUEUE-BRANCH-A'), findsOneWidget);
    expect(find.textContaining('CORR-BRANCH-A'), findsOneWidget);
    expect(find.text('QUEUE-BRANCH-A · In'), findsOneWidget);
    expect(queueReads, contains(('/v1/companies/company-id/attendance/unmapped', branchA)));
    expect(queueReads, contains(('/v1/companies/company-id/attendance/corrections', branchA)));

    expect(find.text('51 · 1 / 2'), findsNWidgets(2));
    expect(find.text('Previous page'), findsNWidgets(2));
    expect(find.text('Next page'), findsNWidgets(2));
    await pumpAttendanceLocale(tester, client, const Locale('ar'));
    expect(find.text('QUEUE-BRANCH-A · دخول'), findsOneWidget);
    expect(find.text('الصفحة السابقة'), findsNWidgets(2));
    expect(find.text('الصفحة التالية'), findsNWidgets(2));
    await pumpAttendanceLocale(tester, client, const Locale('fr'));
    expect(find.text('QUEUE-BRANCH-A · Entrée'), findsOneWidget);
    expect(find.text('Page précédente'), findsNWidgets(2));
    expect(find.text('Page suivante'), findsNWidgets(2));
    await pumpAttendanceLocale(tester, client, const Locale('en'));

    final unmappedBranch = find.byKey(
      const ValueKey('attendance-unmapped-branch'),
    );
    await tester.ensureVisible(unmappedBranch);
    await tester.tap(unmappedBranch);
    await tester.pumpAndSettle();
    expect(find.text('AX-99'), findsNothing);
    holdBranchAQueues = true;
    await tester.ensureVisible(find.text('Next page').first);
    await tester.tap(find.text('Next page').first);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsWidgets);
    expect(
      tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Next page').first,
      ).onPressed,
      isNull,
    );
    expect(pendingBranchAQueues, hasLength(1));
    pendingBranchAQueues.values.single.complete(
      http.Response(
        jsonEncode({
          'events': [],
          'page': 2,
          'page_size': 50,
          'total': 51,
          'total_pages': 2,
        }),
        200,
        headers: {'content-type': 'application/json'},
      ),
    );
    await tester.pumpAndSettle();
    pendingBranchAQueues.clear();
    holdBranchAQueues = false;
    failBranchBQueues = true;
    await tester.tap(find.text('AB-01').last);
    await tester.pumpAndSettle();
    expect(find.text('QUEUE-BRANCH-B'), findsNothing);
    expect(
      find.text('You do not have permission to manage attendance.'),
      findsWidgets,
    );
    expect(
      queueReads,
      contains(('/v1/companies/company-id/attendance/unmapped', branchB)),
    );

    emptyBranchAQueues = true;
    failBranchBQueues = false;
    holdBranchAQueues = true;
    await tester.tap(find.text('AA-01').last);
    await tester.pump();
    expect(find.text('Loading queue…'), findsNWidgets(2));
    for (final entry in pendingBranchAQueues.entries) {
      final body = entry.key.endsWith('/attendance/unmapped')
          ? {'events': <Object>[], 'page': 1, 'page_size': 50, 'total': 0, 'total_pages': 0}
          : {'corrections': <Object>[], 'page': 1, 'page_size': 50, 'total': 0, 'total_pages': 0};
      entry.value.complete(
        http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
    }
    await tester.pumpAndSettle();
    pendingBranchAQueues.clear();
    holdBranchAQueues = false;
    expect(
      find.text(
        'No unmapped attendance movements are available to display for this branch.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'No attendance correction requests are available to display for this branch.',
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_AttendanceSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const AttendancePage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('لا توجد حركات حضور غير معيّنة متاحة للعرض لهذا الفرع.'),
      findsOneWidget,
    );
    expect(
      find.text('لا توجد طلبات تصحيح حضور متاحة للعرض لهذا الفرع.'),
      findsOneWidget,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_AttendanceSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('fr'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const AttendancePage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Aucun mouvement de présence non associé n’est disponible pour cette succursale.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Aucune demande de correction de présence n’est disponible pour cette succursale.',
      ),
      findsOneWidget,
    );

    final reportBranch = find.byKey(
      const ValueKey('attendance-company-report-branch'),
    );
    await tester.ensureVisible(reportBranch);
    await tester.tap(reportBranch);
    await tester.pumpAndSettle();
    await tester.tap(find.text('AB-01').last);
    await tester.pumpAndSettle();
    final calculate = find.text('Calculate company report');
    await tester.ensureVisible(calculate);
    await tester.tap(calculate);
    await tester.pumpAndSettle();
    expect(reportReads, contains(branchB));
    expect(tester.takeException(), isNull);
  });

  testWidgets('creates company holidays and public reference records', (
    tester,
  ) async {
    final rows = <Map<String, dynamic>>[];
    final requests = <Map<String, dynamic>>[];
    final client = holidayPageClient(
      canManage: true,
      holidays: () => rows,
      onCreate: (request) async {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        final row = {...body, 'id': 'synthetic-created-${requests.length}'};
        rows.add(row);
        return _attendanceJson({'holiday': row}, status: 201);
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    final add = find.byKey(const ValueKey('attendance-holiday-add'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-date')),
      '2032-08-05',
    );
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-name-en')),
      'Synthetic company day',
    );
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-name-ar')),
      'يوم شركة اصطناعي',
    );
    final workRequired = find.byKey(
      const ValueKey('attendance-holiday-work-required'),
    );
    await tester.ensureVisible(workRequired);
    await tester.tap(workRequired);
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-save')));
    await tester.pumpAndSettle();
    expect(requests.single, {
      'holiday_on': '2032-08-05',
      'name_ar': 'يوم شركة اصطناعي',
      'name_en': 'Synthetic company day',
      'name_fr': '',
      'work_required': true,
      'holiday_scope': 'company',
      'source_reference': '',
      'public_source_scope': 'not_applicable',
      'public_date_status': 'not_applicable',
    });
    expect(find.textContaining('Synthetic company day'), findsOneWidget);

    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Public-holiday reference').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-date')),
      '2032-08-06',
    );
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-name-en')),
      'Synthetic public reference',
    );
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-source-reference')),
      'SYNTHETIC-SOURCE',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-save')));
    await tester.pumpAndSettle();
    expect(requests.last, {
      'holiday_on': '2032-08-06',
      'name_ar': '',
      'name_en': 'Synthetic public reference',
      'name_fr': '',
      'work_required': false,
      'holiday_scope': 'public_reference',
      'source_reference': 'SYNTHETIC-SOURCE',
      'public_source_scope': 'other_official_source',
      'public_date_status': 'unverified',
    });
    expect(find.textContaining('Synthetic public reference'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey('attendance-holiday-review-synthetic-created-2'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'uses API applicability_status and retries an unchanged scoped rule with the same operation ID',
    (tester) async {
      final holiday = {
        ..._companyHoliday(id: 'synthetic-scoped-holiday'),
        'holiday_scope': 'public_reference',
        'applicability_status': 'applicable',
        'applicability_source': 'company',
        'applicability_effective_from': null,
        'applicability_rule_history': <Map<String, dynamic>>[
          {
            'kind': 'branch_rule',
            'id': 'visible-branch-rule-id',
            'branch_id': 'synthetic-rule-branch',
            'employee_id': null,
            'employment_type_id': null,
            'effective_from': '2032-08-05',
            'applicability': 'not_applicable',
            'reason': 'Synthetic visible branch reason',
          },
          {
            'kind': 'branch_rule',
            'id': 'hidden-other-branch-rule-id',
            'branch_id': 'unauthorized-branch-id',
            'employee_id': null,
            'employment_type_id': null,
            'effective_from': '2032-08-05',
            'applicability': 'applicable',
            'reason': 'Synthetic unrelated branch reason',
          },
          {
            'kind': 'employee_rule',
            'id': 'hidden-employee-rule-id',
            'branch_id': null,
            'employee_id': 'unauthorized-employee-id',
            'employment_type_id': null,
            'effective_from': '2032-08-05',
            'applicability': 'applicable',
            'reason': 'Synthetic unrelated employee reason',
          },
          {
            'kind': 'employment_type_rule',
            'id': 'hidden-type-rule-id',
            'branch_id': null,
            'employee_id': null,
            'employment_type_id': 'unauthorized-employment-type-id',
            'effective_from': '2032-08-05',
            'applicability': 'applicable',
            'reason': 'Synthetic unrelated employment type reason',
          },
        ],
      };
      final operationIds = <String>[];
      final holidayReads = <Map<String, String>>[];
      var attempts = 0;
      final client = holidayPageClient(
        canManage: true,
        includeRuleBranch: true,
        holidays: () => [holiday],
        onHolidayRead: (request) => holidayReads.add(
          Map<String, String>.from(request.url.queryParameters),
        ),
        onRuleCreate: (request) async {
          attempts++;
          operationIds.add(request.headers['x-operation-id']!);
          if (attempts == 1) {
            throw const SocketException('synthetic response lost');
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(request.url.queryParameters, isEmpty);
          expect(body['branch_id'], 'synthetic-rule-branch');
          expect(body.containsKey('employee_id'), isFalse);
          return _attendanceJson({
            'rule': {
              'id': 'synthetic-rule-id',
              'holiday_id': holiday['id'],
              'branch_id': body['branch_id'],
              'employee_id': null,
              'effective_from': body['effective_from'],
              'applicability': body['applicability'],
              'created_at': '2032-01-01T00:00:00Z',
            },
          }, status: 201);
        },
      );
      addTearDown(client.close);
      await pumpHolidayPage(tester, client);

      await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Branch').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('attendance-holiday-context-target')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SYN-01 · Synthetic branch').last);
      await tester.pumpAndSettle();
      expect(
        holidayReads.any(
          (query) => query.length == 1 &&
              query['branch_id'] == 'synthetic-rule-branch',
        ),
        isTrue,
      );

      final addRule = find.byKey(
        const ValueKey('attendance-holiday-rule-add-synthetic-scoped-holiday'),
      );
      expect(addRule, findsOneWidget);
      expect(find.text('Applicable · Company'), findsWidgets);
      final historyExpansion = find.byKey(
        const ValueKey('attendance-holiday-history-synthetic-scoped-holiday'),
      );
      expect(historyExpansion, findsOneWidget);
      await tester.tap(historyExpansion);
      await tester.pumpAndSettle();
      expect(find.textContaining('Synthetic visible branch reason'), findsOneWidget);
      expect(
        find.textContaining('Synthetic unrelated branch reason'),
        findsNothing,
      );
      expect(find.textContaining('Synthetic unrelated employee reason'), findsNothing);
      expect(
        find.textContaining('Synthetic unrelated employment type reason'),
        findsNothing,
      );
      await tester.tap(addRule);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(
          find.byKey(const ValueKey('attendance-holiday-rule-effective-from')),
        ).controller!.text,
        '2032-08-05',
      );
      await tester.enterText(
        find.byKey(const ValueKey('attendance-holiday-rule-reason')),
        'Synthetic audited rule',
      );
      await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
      await tester.pumpAndSettle();
      expect(attempts, 1);

      await tester.tap(addRule);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(
          find.byKey(const ValueKey('attendance-holiday-rule-reason')),
        ).controller!.text,
        'Synthetic audited rule',
      );
      await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(operationIds, hasLength(2));
      expect(operationIds.first, isNotEmpty);
      expect(operationIds[1], operationIds.first);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('employment type rules send only the catalog UUID target', (
    tester,
  ) async {
    final type = {
      'id': '30000000-0000-4000-a000-000000000301',
      'company_id': 'company-id',
      'code': 'PRIVATE_TYPE_CODE',
      'classification': 'contractor',
      'name_ar': 'نوع اصطناعي خاص',
      'name_en': 'Synthetic employment type',
      'name_fr': 'Type d’emploi synthétique',
      'archived': false,
    };
    final holiday = {
      ..._companyHoliday(id: 'synthetic-type-holiday'),
      'holiday_scope': 'public_reference',
      'applicability_status': 'applicable',
      'applicability_source': 'company',
      'applicability_effective_from': null,
      'applicability_rule_history': <Map<String, dynamic>>[
        {
          'kind': 'employment_type_rule',
          'id': 'visible-type-rule-id',
          'employment_type_id': type['id'],
          'effective_from': '2032-08-05',
          'applicability': 'not_applicable',
          'reason': 'Synthetic visible type reason',
        },
        {
          'kind': 'branch_rule',
          'id': 'hidden-type-branch-rule-id',
          'branch_id': 'unauthorized-branch-id',
          'employee_id': null,
          'employment_type_id': null,
          'effective_from': '2032-08-05',
          'applicability': 'applicable',
          'reason': 'Synthetic unrelated branch reason',
        },
        {
          'kind': 'employee_rule',
          'id': 'hidden-type-employee-rule-id',
          'branch_id': null,
          'employee_id': 'unauthorized-employee-id',
          'employment_type_id': null,
          'effective_from': '2032-08-05',
          'applicability': 'applicable',
          'reason': 'Synthetic unrelated employee reason',
        },
        {
          'kind': 'employment_type_rule',
          'id': 'hidden-other-type-rule-id',
          'branch_id': null,
          'employee_id': null,
          'employment_type_id': 'unauthorized-employment-type-id',
          'effective_from': '2032-08-05',
          'applicability': 'applicable',
          'reason': 'Synthetic unrelated employment type reason',
        },
      ],
    };
    final holidayQueries = <Map<String, String>>[];
    Map<String, dynamic>? postedRule;
    final client = holidayPageClient(
      canManage: true,
      employmentTypes: [type],
      holidays: () => [holiday],
      onHolidayRead: (request) => holidayQueries.add(
        Map<String, String>.from(request.url.queryParameters),
      ),
      onRuleCreate: (request) async {
        postedRule = jsonDecode(request.body) as Map<String, dynamic>;
        expect(request.url.queryParameters, isEmpty);
        return _attendanceJson({
          'rule': {
            'id': '40000000-0000-4000-a000-000000000401',
            'holiday_id': holiday['id'],
            'employment_type_id': postedRule!['employment_type_id'],
            'branch_id': null,
            'employee_id': null,
            'effective_from': postedRule!['effective_from'],
            'applicability': postedRule!['applicability'],
            'created_at': '2032-01-01T00:00:00Z',
          },
        }, status: 201);
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employment type').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic employment type').last);
    await tester.pumpAndSettle();

    expect(
      holidayQueries.where((query) => query.containsKey('employment_type_id')),
      isNotEmpty,
    );
    expect(
      holidayQueries
          .where((query) => query.containsKey('employment_type_id'))
          .every(
            (query) => query.length == 1 &&
                query['employment_type_id'] == type['id'],
          ),
      isTrue,
    );
    expect(find.text('Synthetic employment type'), findsWidgets);
    expect(find.text('PRIVATE_TYPE_CODE'), findsNothing);
    expect(find.text('contractor'), findsNothing);
    final historyExpansion = find.byKey(
      const ValueKey('attendance-holiday-history-synthetic-type-holiday'),
    );
    expect(historyExpansion, findsOneWidget);
    await tester.tap(historyExpansion);
    await tester.pumpAndSettle();
    expect(find.textContaining('Synthetic visible type reason'), findsOneWidget);
    expect(
      find.textContaining('Synthetic unrelated branch reason'),
      findsNothing,
    );
    expect(
      find.textContaining('Synthetic unrelated employee reason'),
      findsNothing,
    );
    expect(
      find.textContaining('Synthetic unrelated employment type reason'),
      findsNothing,
    );

    final addRule = find.byKey(
      const ValueKey('attendance-holiday-rule-add-synthetic-type-holiday'),
    );
    expect(addRule, findsOneWidget);
    await tester.tap(addRule);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-effective-from')),
      '2032-08-05',
    );
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-reason')),
      'Synthetic type-scoped reason',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
    await tester.pumpAndSettle();

    expect(postedRule, isNotNull);
    expect(postedRule!.keys.toSet(), {
      'employment_type_id',
      'effective_from',
      'applicability',
      'reason',
    });
    expect(postedRule!['employment_type_id'], type['id']);
    expect(postedRule!['reason'], 'Synthetic type-scoped reason');
    expect(tester.takeException(), isNull);
  });

  testWidgets('employee history and target options remain employee scoped', (
    tester,
  ) async {
    const allowedEmployeeId = 'synthetic-allowed-employee';
    const deniedEmployeeId = 'synthetic-denied-employee';
    const allowedBranchId = 'synthetic-allowed-branch';
    final holiday = {
      ..._companyHoliday(id: 'synthetic-employee-holiday'),
      'holiday_scope': 'public_reference',
      'applicability_status': 'applicable',
      'applicability_source': 'company',
      'applicability_effective_from': null,
      'applicability_rule_history': <Map<String, dynamic>>[
        {
          'kind': 'employee_rule',
          'id': 'visible-employee-rule-id',
          'branch_id': null,
          'employee_id': allowedEmployeeId,
          'employment_type_id': null,
          'effective_from': '2032-08-05',
          'applicability': 'not_applicable',
          'reason': 'Synthetic visible employee reason',
        },
        {
          'kind': 'employee_rule',
          'id': 'hidden-other-employee-rule-id',
          'branch_id': null,
          'employee_id': deniedEmployeeId,
          'employment_type_id': null,
          'effective_from': '2032-08-05',
          'applicability': 'applicable',
          'reason': 'Synthetic unrelated employee reason',
        },
        {
          'kind': 'branch_rule',
          'id': 'hidden-employee-branch-rule-id',
          'branch_id': 'unauthorized-branch-id',
          'employee_id': null,
          'employment_type_id': null,
          'effective_from': '2032-08-05',
          'applicability': 'applicable',
          'reason': 'Synthetic unrelated branch reason',
        },
        {
          'kind': 'employment_type_rule',
          'id': 'hidden-employee-type-rule-id',
          'branch_id': null,
          'employee_id': null,
          'employment_type_id': 'unauthorized-employment-type-id',
          'effective_from': '2032-08-05',
          'applicability': 'applicable',
          'reason': 'Synthetic unrelated employment type reason',
        },
      ],
    };
    final holidayQueries = <Map<String, String>>[];
    var ruleWrites = 0;
    final client = holidayPageClient(
      canManage: false,
      canReadSensitive: false,
      directoryEmployees: [
        {
          'id': allowedEmployeeId,
          'employee_no': 'ALLOW-01',
          'status': 'active',
          'hire_date': '2020-01-01',
          'version': 1,
          'branch_id': allowedBranchId,
          'can_manage': true,
          'can_read_sensitive': true,
          'personal': {'name_en': 'Allowed synthetic employee'},
        },
        {
          'id': deniedEmployeeId,
          'employee_no': 'DENY-99',
          'status': 'active',
          'hire_date': '2020-01-01',
          'version': 1,
          'branch_id': allowedBranchId,
          'can_manage': false,
          'can_read_sensitive': false,
          'personal': {'name_en': 'Hidden synthetic employee'},
        },
      ],
      directoryBranches: [
        {
          'id': allowedBranchId,
          'code': 'ALLOW-BR',
          'name_ar': 'فرع مسموح',
          'name_en': 'Allowed branch',
          'name_fr': 'Succursale autorisée',
          'version': 1,
          'archived': false,
          'can_manage_employees': true,
          'can_read_sensitive': true,
          'can_create_employee': false,
        },
      ],
      branchDirectory: [
        {
          'id': allowedBranchId,
          'code': 'ALLOW-BR',
          'name_ar': 'فرع مسموح',
          'name_en': 'Allowed branch',
          'name_fr': 'Succursale autorisée',
          'version': 1,
          'archived': false,
          'can_read_attendance': true,
          'can_manage_attendance': true,
        },
        {
          'id': 'unauthorized-branch-id',
          'code': 'DENY-BR',
          'name_ar': 'فرع مخفي',
          'name_en': 'Hidden branch',
          'name_fr': 'Succursale cachée',
          'version': 1,
          'archived': false,
          'can_read_attendance': false,
          'can_manage_attendance': false,
        },
      ],
      holidays: () => [holiday],
      onHolidayRead: (request) => holidayQueries.add(
        Map<String, String>.from(request.url.queryParameters),
      ),
      onRuleCreate: (request) async {
        ruleWrites++;
        return _attendanceJson({'error': 'unexpected_write'}, status: 500);
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context-target')));
    await tester.pumpAndSettle();
    expect(find.text('ALLOW-BR · Allowed branch'), findsOneWidget);
    expect(find.text('DENY-BR · Hidden branch'), findsNothing);
    await tester.tap(find.text('ALLOW-BR · Allowed branch').last);
    await tester.pumpAndSettle();
    expect(
      holidayQueries.any(
        (query) => query.length == 1 && query['branch_id'] == allowedBranchId,
      ),
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employee').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context-target')));
    await tester.pumpAndSettle();
    expect(find.text('ALLOW-01'), findsOneWidget);
    expect(find.text('DENY-99'), findsNothing);
    await tester.tap(find.text('ALLOW-01').last);
    await tester.pumpAndSettle();

    expect(
      holidayQueries.any(
        (query) => query.length == 1 && query['employee_id'] == allowedEmployeeId,
      ),
      isTrue,
    );
    expect(
      holidayQueries.any((query) => query.values.contains(deniedEmployeeId)),
      isFalse,
    );
    expect(
      holidayQueries.any(
        (query) => query.values.contains('unauthorized-branch-id'),
      ),
      isFalse,
    );
    final historyExpansion = find.byKey(
      const ValueKey('attendance-holiday-history-synthetic-employee-holiday'),
    );
    expect(historyExpansion, findsOneWidget);
    await tester.tap(historyExpansion);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Synthetic visible employee reason'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Synthetic unrelated employee reason'),
      findsNothing,
    );
    expect(
      find.textContaining('Synthetic unrelated branch reason'),
      findsNothing,
    );
    expect(
      find.textContaining('Synthetic unrelated employment type reason'),
      findsNothing,
    );
    expect(ruleWrites, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('employment type context without a target prompts without denial', (
    tester,
  ) async {
    var employmentTypeHolidayReads = 0;
    final client = holidayPageClient(
      canManage: true,
      employmentTypes: [
        {
          'id': '30000000-0000-4000-a000-000000000302',
          'company_id': 'company-id',
          'code': 'EMPTY_TARGET_TYPE',
          'classification': 'full_time',
          'name_ar': 'نوع هدف فارغ',
          'name_en': 'Empty target type',
          'name_fr': 'Type cible vide',
          'archived': false,
        },
      ],
      holidays: () => const [],
      onHolidayRead: (request) {
        if (request.url.queryParameters.containsKey('employment_type_id')) {
          employmentTypeHolidayReads++;
        }
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employment type').last);
    await tester.pumpAndSettle();

    expect(find.text('Select an employment type to view its rules.'),
        findsOneWidget);
    expect(
      find.text('You do not have permission to view holiday applicability in this scope.'),
      findsNothing,
    );
    expect(employmentTypeHolidayReads, 0);
    expect(
      find.byKey(const ValueKey('attendance-holiday-target-employment-type')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('employment type calendar exposes its loading state', (
    tester,
  ) async {
    final type = {
      'id': '30000000-0000-4000-a000-000000000306',
      'company_id': 'company-id',
      'code': 'LOADING_TYPE',
      'classification': 'full_time',
      'name_ar': 'نوع التحميل',
      'name_en': 'Loading type',
      'name_fr': 'Type de chargement',
      'archived': false,
    };
    final holiday = {
      ..._companyHoliday(id: 'synthetic-loading-type-holiday'),
      'holiday_scope': 'public_reference',
      'applicability_status': 'applicable',
      'applicability_rule_history': <Map<String, dynamic>>[],
    };
    final response = Completer<http.Response>();
    final client = holidayPageClient(
      canManage: true,
      employmentTypes: [type],
      holidays: () => [holiday],
      onHolidayReadResponse: (request) =>
          request.url.queryParameters.containsKey('employment_type_id')
          ? response.future
          : Future.value(_attendanceJson({'holidays': [holiday]})),
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employment type').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Loading type').last);
    await tester.pump();

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    response.complete(_attendanceJson({'holidays': [holiday]}));
    await tester.pumpAndSettle();
    expect(find.textContaining('Synthetic company holiday'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scoped rule validation prevents writes and 409 feedback is generic', (
    tester,
  ) async {
    final type = {
      'id': '30000000-0000-4000-a000-000000000303',
      'company_id': 'company-id',
      'code': 'VALIDATION_TYPE',
      'classification': 'fixed_term',
      'name_ar': 'نوع التحقق',
      'name_en': 'Validation type',
      'name_fr': 'Type de validation',
      'archived': false,
    };
    final holiday = {
      ..._companyHoliday(id: 'synthetic-validation-holiday'),
      'holiday_scope': 'public_reference',
      'applicability_status': 'applicable',
      'applicability_rule_history': <Map<String, dynamic>>[],
    };
    var attempts = 0;
    final client = holidayPageClient(
      canManage: true,
      employmentTypes: [type],
      holidays: () => [holiday],
      onRuleCreate: (_) async {
        attempts++;
        return _attendanceJson({'error': 'employee_conflict'}, status: 409);
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employment type').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Validation type').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('attendance-holiday-rule-add-synthetic-validation-holiday')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
    await tester.pumpAndSettle();
    expect(attempts, 0);
    expect(find.text('Enter a reason for the rule.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-reason')),
      'Synthetic reason with no effective date',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
    await tester.pumpAndSettle();
    expect(attempts, 0);
    expect(find.text('Select an effective date.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-effective-from')),
      '2032-08-06',
    );
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-reason')),
      'Synthetic invalid date reason',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
    await tester.pumpAndSettle();
    expect(attempts, 0);
    expect(
      find.text('The rule effective date cannot be later than the holiday date.'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-effective-from')),
      '2032-08-05',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
    await tester.pumpAndSettle();
    expect(attempts, 1);
    expect(
      find.text(
        'The rule could not be saved because of a conflict or closed attendance period. Your form values were kept.',
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<TextFormField>(
        find.byKey(const ValueKey('attendance-holiday-rule-reason')),
      ).controller!.text,
      'Synthetic invalid date reason',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('company managers without sensitive read cannot select employment type', (
    tester,
  ) async {
    var employmentTypeReads = 0;
    final client = holidayPageClient(
      canManage: true,
      canReadSensitive: false,
      holidays: () => const [],
      onEmploymentTypesRead: (_) => employmentTypeReads++,
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    expect(
      find.byKey(const ValueKey('attendance-holiday-context')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('attendance-holiday-target-employment-type')),
      findsNothing,
    );
    expect(employmentTypeReads, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty employment type catalogue keeps the company calendar available', (
    tester,
  ) async {
    var employmentTypeReads = 0;
    final holiday = _companyHoliday(
      id: 'synthetic-empty-catalog-holiday',
      date: '2032-08-05',
    );
    final client = holidayPageClient(
      canManage: true,
      employmentTypes: const [],
      holidays: () => [holiday],
      onEmploymentTypesRead: (_) => employmentTypeReads++,
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    expect(employmentTypeReads, 1);
    expect(find.textContaining('Synthetic company holiday'), findsOneWidget);
    expect(
      find.text(
        'Could not load the employment type catalogue. The company calendar remains available.',
      ),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    expect(find.text('Employment type'), findsNothing);
    expect(
      find.byKey(const ValueKey('attendance-holiday-target-employment-type')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('employment type catalogue request exposes initial loading state', (
    tester,
  ) async {
    final catalogResponse = Completer<http.Response>();
    final holiday = _companyHoliday(
      id: 'synthetic-pending-catalog-holiday',
      date: '2032-08-05',
    );
    final client = holidayPageClient(
      canManage: true,
      holidays: () => [holiday],
      onEmploymentTypesReadResponse: (_) => catalogResponse.future,
    );
    addTearDown(client.close);
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await pumpAttendanceLocale(
      tester,
      client,
      const Locale('en'),
      settle: false,
    );
    await tester.pump();

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.textContaining('Synthetic company holiday'), findsNothing);
    catalogResponse.complete(
      _attendanceJson({
        'employment_types': [
          {
            'id': '30000000-0000-4000-a000-000000000307',
            'company_id': 'company-id',
            'code': 'PENDING_TYPE',
            'classification': 'full_time',
            'name_ar': 'نوع مكتمل',
            'name_en': 'Loaded type',
            'name_fr': 'Type chargé',
            'archived': false,
          },
        ],
        'can_manage': true,
      }),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Synthetic company holiday'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch-only users do not see the employment type context', (
    tester,
  ) async {
    var employmentTypeReads = 0;
    final client = holidayPageClient(
      canManage: false,
      canReadSensitive: false,
      includeRuleBranch: true,
      holidays: () => const [],
      onEmploymentTypesRead: (_) => employmentTypeReads++,
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    expect(find.text('Branch'), findsOneWidget);
    expect(find.text('Employment type'), findsNothing);
    expect(
      find.byKey(const ValueKey('attendance-holiday-target-employment-type')),
      findsNothing,
    );
    expect(employmentTypeReads, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sensitive-only company readers do not see the type selector', (
    tester,
  ) async {
    var employmentTypeReads = 0;
    final client = holidayPageClient(
      canManage: false,
      canReadSensitive: true,
      holidays: () => const [],
      onEmploymentTypesRead: (_) => employmentTypeReads++,
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    expect(find.text('Employment type'), findsNothing);
    expect(
      find.byKey(const ValueKey('attendance-holiday-target-employment-type')),
      findsNothing,
    );
    expect(employmentTypeReads, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('employment type catalog failure stays visible with company calendar', (
    tester,
  ) async {
    final holiday = _companyHoliday(
      id: 'synthetic-catalog-failure-holiday',
      date: '2032-08-05',
    );
    final client = holidayPageClient(
      canManage: true,
      employmentTypesStatus: 503,
      holidays: () => [holiday],
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    expect(
      find.text(
        'Could not load the employment type catalogue. The company calendar remains available.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Synthetic company holiday'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic employment type rule UI remains RTL', (tester) async {
    final type = {
      'id': '30000000-0000-4000-a000-000000000304',
      'company_id': 'company-id',
      'code': 'AR_TYPE_PRIVATE',
      'classification': 'temporary',
      'name_ar': 'نوع التوظيف الاصطناعي',
      'name_en': 'Synthetic Arabic type',
      'name_fr': 'Type arabe synthétique',
      'archived': false,
    };
    final holiday = {
      ..._companyHoliday(id: 'synthetic-arabic-type-holiday'),
      'holiday_scope': 'public_reference',
      'applicability_status': 'applicable',
      'applicability_rule_history': <Map<String, dynamic>>[],
    };
    final client = holidayPageClient(
      canManage: true,
      employmentTypes: [type],
      holidays: () => [holiday],
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client, locale: const Locale('ar'));

    expect(
      Directionality.of(
        tester.element(find.byKey(const ValueKey('attendance-holiday-context'))),
      ),
      TextDirection.rtl,
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('نوع التوظيف').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('نوع التوظيف الاصطناعي').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('attendance-holiday-rule-add-synthetic-arabic-type-holiday')),
    );
    await tester.pumpAndSettle();
    expect(find.text('قاعدة انطباق محددة النطاق'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('attendance-holiday-rule-effective-from')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('attendance-holiday-rule-reason')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('French employment type rule conflict feedback is localized', (
    tester,
  ) async {
    final type = {
      'id': '30000000-0000-4000-a000-000000000305',
      'company_id': 'company-id',
      'code': 'FR_TYPE_PRIVATE',
      'classification': 'part_time',
      'name_ar': 'نوع فرنسي اصطناعي',
      'name_en': 'Synthetic French type',
      'name_fr': 'Type français synthétique',
      'archived': false,
    };
    final holiday = {
      ..._companyHoliday(id: 'synthetic-french-type-holiday'),
      'holiday_scope': 'public_reference',
      'applicability_status': 'applicable',
      'applicability_rule_history': <Map<String, dynamic>>[],
    };
    final client = holidayPageClient(
      canManage: true,
      employmentTypes: [type],
      holidays: () => [holiday],
      onRuleCreate: (_) async =>
          _attendanceJson({'error': 'employee_conflict'}, status: 409),
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client, locale: const Locale('fr'));

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type d’emploi').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type français synthétique').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('attendance-holiday-rule-add-synthetic-french-type-holiday')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Règle d’applicabilité ciblée'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-effective-from')),
      '2032-08-05',
    );
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-reason')),
      'Motif synthétique',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'La règle n’a pas pu être enregistrée en raison d’un conflit ou d’une période de présence clôturée. Les valeurs du formulaire sont conservées.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('rotates a failed holiday rule operation ID after editing its draft', (
    tester,
  ) async {
    final holiday = {
      ..._companyHoliday(id: 'synthetic-edited-holiday'),
      'holiday_scope': 'public_reference',
      'applicability_status': 'applicable',
      'applicability_source': 'company',
      'applicability_effective_from': null,
      'applicability_rule_history': <Map<String, dynamic>>[],
    };
    final operationIds = <String>[];
    var attempts = 0;
    final client = holidayPageClient(
      canManage: true,
      includeRuleBranch: true,
      holidays: () => [holiday],
      onRuleCreate: (request) async {
        attempts++;
        operationIds.add(request.headers['x-operation-id']!);
        if (attempts == 1) {
          return _attendanceJson({'error': 'synthetic_unavailable'}, status: 500);
        }
        return _attendanceJson({
          'rule': {
            'id': 'synthetic-edited-rule-id',
            'holiday_id': holiday['id'],
            'branch_id': 'synthetic-rule-branch',
            'employee_id': null,
            'effective_from': '2032-08-05',
            'applicability': 'applicable',
            'created_at': '2032-01-01T00:00:00Z',
          },
        }, status: 201);
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-context-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SYN-01 · Synthetic branch').last);
    await tester.pumpAndSettle();
    final addRule = find.byKey(
      const ValueKey('attendance-holiday-rule-add-synthetic-edited-holiday'),
    );
    await tester.tap(addRule);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-reason')),
      'Original synthetic reason',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
    await tester.pumpAndSettle();
    await tester.tap(addRule);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-rule-reason')),
      'Edited synthetic reason',
    );
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-rule-submit')));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(operationIds, hasLength(2));
    expect(operationIds.first, isNot(operationIds.last));
    expect(tester.takeException(), isNull);
  });

  testWidgets('rejects invalid holiday date, names, and public source in French', (
    tester,
  ) async {
    var createCalls = 0;
    final client = holidayPageClient(
      canManage: true,
      holidays: () => const [],
      onCreate: (_) async {
        createCalls++;
        return _attendanceJson({'holiday': <String, dynamic>{}}, status: 201);
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client, locale: const Locale('fr'));

    final add = find.byKey(const ValueKey('attendance-holiday-add'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();

    final date = find.byKey(const ValueKey('attendance-holiday-date'));
    final nameEn = find.byKey(const ValueKey('attendance-holiday-name-en'));
    final save = find.byKey(const ValueKey('attendance-holiday-save'));
    await tester.enterText(date, '2032-02-30');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Saisissez une date valide AAAA-MM-JJ.'), findsOneWidget);
    expect(find.text('Saisissez au moins un nom.'), findsWidgets);
    expect(createCalls, 0);

    await tester.enterText(date, '2032-08-06');
    await tester.enterText(nameEn, 'Synthetic public reference');
    await tester.tap(find.byKey(const ValueKey('attendance-holiday-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Référence de jour férié public').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('attendance-holiday-source-reference')),
      '   ',
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      find.text('Saisissez un lien ou une référence source.'),
      findsOneWidget,
    );
    expect(createCalls, 0);
    expect(find.text('Synthetic public reference'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only company holidays have no management actions in Arabic RTL', (
    tester,
  ) async {
    final holiday = _companyHoliday();
    final publicReference = {
      'id': 'synthetic-public-reference',
      'holiday_on': '2032-08-06',
      'name_ar': 'مرجع عطلة اصطناعي',
      'holiday_scope': 'public_reference',
      'source_reference': 'SYNTHETIC-SOURCE',
      'public_source_scope': 'other_official_source',
      'public_date_status': 'unverified',
      'applicability_status': 'review_required',
      'work_required': false,
    };
    final client = holidayPageClient(
      canManage: false,
      holidays: () => [holiday, publicReference],
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client, locale: const Locale('ar'));

    final row = find.byKey(
      const ValueKey('attendance-holiday-synthetic-company-holiday'),
    );
    await tester.ensureVisible(row);
    expect(find.textContaining('عطلة شركة اصطناعية'), findsOneWidget);
    expect(find.text('عطلة شركة'), findsOneWidget);
    expect(Directionality.of(tester.element(row)), TextDirection.rtl);
    expect(find.byKey(const ValueKey('attendance-holiday-add')), findsNothing);
    expect(find.byKey(const ValueKey('attendance-holiday-import')), findsNothing);
    expect(
      find.byKey(const ValueKey('attendance-holiday-bundled-2026')),
      findsNothing,
    );
    expect(find.byTooltip('أرشفة'), findsNothing);
    expect(
      find.byKey(
        const ValueKey('attendance-holiday-review-synthetic-public-reference'),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('archive confirmation cancellation and success update the row', (
    tester,
  ) async {
    final rows = <Map<String, dynamic>>[_companyHoliday()];
    var archiveCalls = 0;
    final client = holidayPageClient(
      canManage: true,
      holidays: () => rows,
      onArchive: (request) async {
        archiveCalls++;
        expect(
          request.url.path,
          endsWith('/synthetic-company-holiday/archive'),
        );
        expect(request.headers['x-operation-id'], isNotEmpty);
        rows.clear();
        return _attendanceJson({});
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    final archive = find.byTooltip('Archive');
    await tester.ensureVisible(archive);
    await tester.tap(archive);
    await tester.pumpAndSettle();
    expect(find.text('Archive this holiday?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(archiveCalls, 0);
    expect(find.textContaining('Synthetic company holiday'), findsOneWidget);

    await tester.ensureVisible(archive);
    await tester.tap(archive);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive').last);
    await tester.pumpAndSettle();
    expect(archiveCalls, 1);
    expect(find.textContaining('Synthetic company holiday'), findsNothing);
    expect(find.text('No company holidays recorded.'), findsOneWidget);
  });

  testWidgets('archive failure keeps the company holiday row visible', (
    tester,
  ) async {
    final rows = <Map<String, dynamic>>[_companyHoliday()];
    var archiveCalls = 0;
    var holidayReads = 0;
    final client = holidayPageClient(
      canManage: true,
      holidays: () {
        holidayReads++;
        return rows;
      },
      onArchive: (_) async {
        archiveCalls++;
        return _attendanceJson({'error': 'synthetic_forbidden'}, status: 403);
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(tester, client);

    final archive = find.byTooltip('Archive');
    await tester.ensureVisible(archive);
    await tester.tap(archive);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive').last);
    await tester.pumpAndSettle();
    expect(archiveCalls, 1);
    expect(holidayReads, 1);
    expect(find.textContaining('Synthetic company holiday'), findsOneWidget);
    expect(find.text('You do not have permission to manage attendance.'), findsOneWidget);
  });

  testWidgets('calendar import sends a synthetic reference and displays it', (
    tester,
  ) async {
    final rows = <Map<String, dynamic>>[];
    Map<String, dynamic>? importBody;
    final client = holidayPageClient(
      canManage: true,
      holidays: () => rows,
      onImport: (request) async {
        expect(request.headers['x-operation-id'], isNotEmpty);
        importBody = jsonDecode(request.body) as Map<String, dynamic>;
        final imported = importBody!['entries'] as List<dynamic>;
        rows.add({
          'id': 'synthetic-imported-reference',
          ...Map<String, dynamic>.from(imported.single as Map),
          'holiday_scope': 'public_reference',
          'applicability_status': 'review_required',
        });
        return _attendanceJson({
          'result': {'imported_count': 1, 'skipped_count': 0},
        });
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(
      tester,
      client,
      importFiles: _SyntheticAttendanceImportFiles(
        PickedAttendanceImport(
          name: 'synthetic_calendar.csv',
          bytes: utf8.encode(_syntheticHolidayCsv),
        ),
      ),
    );

    final import = find.byKey(const ValueKey('attendance-holiday-import'));
    await tester.ensureVisible(import);
    await tester.tap(import);
    await tester.pumpAndSettle();
    expect(find.textContaining('synthetic_calendar.csv'), findsOneWidget);
    expect(find.textContaining('References: 1'), findsOneWidget);
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    expect(importBody, {
      'calendar_year': 2032,
      'entries': [
        {
          'holiday_on': '2032-08-05',
          'name_ar': '',
          'name_en': 'Synthetic imported reference',
          'name_fr': '',
          'source_reference': 'SYNTHETIC-SOURCE',
          'public_source_scope': 'other_official_source',
          'public_date_status': 'unverified',
        },
      ],
    });
    expect(find.textContaining('Synthetic imported reference'), findsOneWidget);
    expect(find.textContaining('Imported 1 references'), findsOneWidget);
  });

  testWidgets('calendar import failure leaves existing company holidays intact', (
    tester,
  ) async {
    final rows = <Map<String, dynamic>>[_companyHoliday()];
    var importCalls = 0;
    var holidayReads = 0;
    final client = holidayPageClient(
      canManage: true,
      holidays: () {
        holidayReads++;
        return rows;
      },
      onImport: (_) async {
        importCalls++;
        return _attendanceJson({'error': 'synthetic_transport_failure'}, status: 500);
      },
    );
    addTearDown(client.close);
    await pumpHolidayPage(
      tester,
      client,
      importFiles: _SyntheticAttendanceImportFiles(
        PickedAttendanceImport(
          name: 'synthetic_calendar.csv',
          bytes: utf8.encode(_syntheticHolidayCsv),
        ),
      ),
    );

    final import = find.byKey(const ValueKey('attendance-holiday-import'));
    await tester.ensureVisible(import);
    await tester.tap(import);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    expect(importCalls, 1);
    expect(holidayReads, 1);
    expect(find.textContaining('Synthetic company holiday'), findsOneWidget);
    expect(find.text('Could not save attendance movements.'), findsOneWidget);
  });
}
