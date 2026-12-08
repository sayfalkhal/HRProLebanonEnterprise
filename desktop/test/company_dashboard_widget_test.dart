import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/company_dashboard.dart';
import 'package:hrpro_desktop/presentation/attendance_page.dart';
import 'package:hrpro_desktop/presentation/report_center_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _DashboardSession extends SessionController {
  @override
  String? build() => 'dashboard-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  http.Response reportsCatalogResponse({
    required bool attendance,
    required bool payroll,
  }) => http.Response(
    jsonEncode({
      'reports': [
        {'id': 'attendance', 'capabilities': {'can_read': attendance}},
        {'id': 'payroll', 'capabilities': {'can_read': payroll}},
      ],
    }),
    200,
    headers: {'content-type': 'application/json'},
  );

  http.Response branchesResponse({bool canReadAttendance = false}) =>
      http.Response(
        jsonEncode({
          'branches': [
            if (canReadAttendance)
              {
                'id': 'branch-id',
                'code': 'B1',
                'name_ar': 'فرع',
                'name_en': 'Branch',
                'name_fr': 'Succursale',
                'version': 1,
                'archived': false,
                'can_read_attendance': true,
                'can_manage_attendance': false,
              },
          ],
          'can_manage': false,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );

  testWidgets('report catalog hides attendance without the report read scope', (
    tester,
  ) async {
    const employeeReadOnlyCompany = Company(
      'company-id',
      'LB01',
      {'ar': 'شركة اختبار', 'en': 'Test company', 'fr': 'Société test'},
      canManageEmployees: true,
      canReadSensitive: false,
    );
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      if (request.url.path == '/v1/companies/company-id/reports/catalog') {
        expect(request.url.queryParameters, isEmpty);
        return reportsCatalogResponse(attendance: false, payroll: false);
      }
      expect(request.url.path, '/v1/companies/company-id/branches');
      return branchesResponse();
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_DashboardSession.new),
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
          home: const ReportCenterPage(company: employeeReadOnlyCompany),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('report-center-attendance')), findsNothing);
    expect(find.byKey(const ValueKey('report-center-payroll')), findsNothing);
    expect(find.text('No reports are available for your access.'), findsOneWidget);
    expect(find.byKey(const ValueKey('report-center-catalog-retry')), findsNothing);
  });

  testWidgets('company sensitive read without employee row visibility hides attendance', (
    tester,
  ) async {
    const sensitiveOnlyCompany = Company(
      'company-id',
      'LB01',
      {'ar': 'شركة اختبار', 'en': 'Test company', 'fr': 'Société test'},
      canReadSensitive: true,
    );
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      if (request.url.path == '/v1/companies/company-id/reports/catalog') {
        expect(request.url.queryParameters, isEmpty);
        return reportsCatalogResponse(attendance: false, payroll: true);
      }
      expect(request.url.path, '/v1/companies/company-id/branches');
      return branchesResponse();
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_DashboardSession.new),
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
          home: const ReportCenterPage(company: sensitiveOnlyCompany),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('report-center-attendance')), findsNothing);
    expect(find.byKey(const ValueKey('report-center-payroll')), findsOneWidget);
  });

  testWidgets('branch-only attendance capability exposes attendance only', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      if (request.url.path == '/v1/companies/company-id/reports/catalog') {
        expect(request.url.queryParameters, isEmpty);
        return reportsCatalogResponse(attendance: false, payroll: false);
      }
      expect(request.url.path, '/v1/companies/company-id/branches');
      return branchesResponse(canReadAttendance: true);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_DashboardSession.new),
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
          home: const ReportCenterPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('report-center-attendance')), findsOneWidget);
    expect(find.byKey(const ValueKey('report-center-payroll')), findsNothing);
  });

  testWidgets('missing or malformed company catalog capabilities fail closed', (
    tester,
  ) async {
    for (final malformedReports in [
      [
        {'id': 'attendance', 'capabilities': {'can_read': true}},
      ],
      [
        {'id': 'attendance', 'capabilities': {'can_read': true}},
        {'id': 'payroll', 'capabilities': 'invalid'},
      ],
      [
        {'id': 'attendance', 'capabilities': {'can_read': 'true'}},
        {'id': 'payroll', 'capabilities': {'can_read': false}},
      ],
      [
        {'id': 'attendance', 'capabilities': {'can_read': true}},
        {'id': 'attendance', 'capabilities': {'can_read': true}},
        {'id': 'payroll', 'capabilities': {'can_read': true}},
      ],
    ]) {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        if (request.url.path == '/v1/companies/company-id/reports/catalog') {
          expect(request.url.queryParameters, isEmpty);
          return http.Response(
            jsonEncode({'reports': malformedReports}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.url.path, '/v1/companies/company-id/branches');
        return branchesResponse();
      });
      addTearDown(client.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith(_DashboardSession.new),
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
            home: const ReportCenterPage(company: company),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('report-center-attendance')), findsNothing);
      expect(find.byKey(const ValueKey('report-center-payroll')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('catalog timeout shows retry, while success uses branch capability', (
    tester,
  ) async {
    var catalogReads = 0;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      if (request.url.path == '/v1/companies/company-id/reports/catalog') {
        expect(request.url.queryParameters, isEmpty);
        catalogReads++;
        if (catalogReads == 1) {
          throw TimeoutException('synthetic report catalog timeout');
        }
        return reportsCatalogResponse(attendance: false, payroll: false);
      }
      expect(request.url.path, '/v1/companies/company-id/branches');
      return branchesResponse(canReadAttendance: true);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_DashboardSession.new),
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
          home: const ReportCenterPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(catalogReads, 1);
    expect(find.byKey(const ValueKey('report-center-attendance')), findsNothing);
    expect(find.byKey(const ValueKey('report-center-payroll')), findsNothing);
    expect(
      find.text(
        'Could not load the report catalog. Retry; report cards stay hidden until it loads.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('report-center-catalog-retry')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('report-center-catalog-retry')));
    await tester.pumpAndSettle();

    expect(catalogReads, 2);
    expect(find.byKey(const ValueKey('report-center-catalog-retry')), findsNothing);
    expect(find.byKey(const ValueKey('report-center-attendance')), findsOneWidget);
    expect(find.byKey(const ValueKey('report-center-payroll')), findsNothing);
    expect(find.text('No reports are available for your access.'), findsNothing);
  });

  for (final localeCase in [
    (
      locale: const Locale('ar'),
      error: 'تعذر تحميل قائمة التقارير. أعد المحاولة؛ تبقى البطاقات مخفية حتى نجاح التحميل.',
    ),
    (
      locale: const Locale('fr'),
      error: 'Impossible de charger le catalogue des rapports. Réessayez ; les cartes restent masquées jusque-là.',
    ),
  ]) {
    testWidgets(
      'catalog failure and retry are localized in ${localeCase.locale.languageCode}',
      (tester) async {
        final client = MockClient((request) async {
          expect(request.method, 'GET');
          if (request.url.path == '/v1/companies/company-id/reports/catalog') {
            throw TimeoutException('synthetic report catalog timeout');
          }
          expect(request.url.path, '/v1/companies/company-id/branches');
          return branchesResponse();
        });
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionProvider.overrideWith(_DashboardSession.new),
              hostProvider.overrideWithValue(
                HostClient(
                  Uri.parse('https://server200:8788'),
                  client,
                  allowLoopbackHttp: false,
                ),
              ),
            ],
            child: MaterialApp(
              locale: localeCase.locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: const ReportCenterPage(company: company),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(localeCase.error), findsOneWidget);
        expect(find.byKey(const ValueKey('report-center-catalog-retry')), findsOneWidget);
        expect(find.byKey(const ValueKey('report-center-attendance')), findsNothing);
        expect(find.byKey(const ValueKey('report-center-payroll')), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'shows real scoped metrics and uses Arabic RTL on a small screen',
    (tester) async {
      final client = MockClient((request) async {
        if (request.url.path ==
            '/v1/companies/company-id/training/providers') {
          return http.Response(
            jsonEncode({
              'providers': [],
              'capabilities': {
                'can_read': true,
                'can_manage': false,
                'can_enroll': false,
                'can_record_attendance': false,
                'can_review': false,
                'can_export': false,
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path ==
            '/v1/companies/company-id/training/sessions') {
          return http.Response(
            jsonEncode({
              'sessions': [],
              'capabilities': {
                'can_read': true,
                'can_manage': false,
                'can_enroll': false,
                'can_record_attendance': false,
                'can_review': false,
                'can_export': false,
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        expect(request.method, 'GET');
        expect(request.url.path, '/v1/companies/company-id/dashboard');
        expect(
          request.headers['authorization'],
          'Bearer dashboard-test-session',
        );
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'employees': {
                'active': 4,
                'suspended': 1,
                'terminated': 2,
                'hired_this_month': 1,
              },
              'branches': 2,
              'organization_units': {
                'department': 2,
                'section': 1,
                'team': 1,
                'cost_center': 0,
              },
              'permissions': {
                'employees': true,
                'branches': true,
                'organization': true,
              },
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      await tester.binding.setSurfaceSize(const Size(512, 384));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith(_DashboardSession.new),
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
            home: const CompanyDashboardPage(company: company),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('لوحة التحكم'), findsOneWidget);
      expect(find.text('شركة اختبار · LB01'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('4'), findsNWidgets(2));
      expect(find.text('الفروع'), findsNWidgets(2));
      expect(find.text('الموظفون'), findsOneWidget);
      expect(find.byKey(const ValueKey('dashboard-training-catalog-entry')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('dashboard-training-sessions-entry')),
          findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('لوحة التحكم'))),
        TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'shows and opens attendance for a branch-only reader after loading branches',
    (tester) async {
      final branchesPending = Completer<http.Response>();
      var firstBranchRequest = true;
      var branchRequestStarted = false;
      final branchRows = [
        {
          'id': 'branch-attendance',
          'code': 'BA01',
          'version': 1,
          'archived': false,
          'name_ar': 'فرع الحضور',
          'name_en': 'Attendance branch',
          'name_fr': 'Succursale présence',
          'can_read_attendance': true,
          'can_manage_attendance': false,
        },
      ];
      final branchResponse = http.Response(
        jsonEncode({'branches': branchRows, 'can_manage': false}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      final client = MockClient((request) async {
        if (request.url.path == '/v1/companies/company-id/dashboard') {
          return http.Response(
            jsonEncode({'error': 'forbidden'}),
            403,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path == '/v1/companies/company-id/branches') {
          branchRequestStarted = true;
          if (firstBranchRequest) {
            firstBranchRequest = false;
            return branchesPending.future;
          }
          return branchResponse;
        }
        if (request.url.path == '/v1/companies/company-id/employees') {
          return http.Response(
            jsonEncode({
              'employees': [],
              'branches': branchRows,
              'organization_units': [],
              'can_manage': false,
              'can_read_sensitive': false,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path ==
            '/v1/companies/company-id/attendance/devices') {
          return http.Response(
            jsonEncode({'devices': []}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path ==
            '/v1/companies/company-id/attendance/corrections') {
          return http.Response(
            jsonEncode({
              'corrections': [],
              'branch_id': 'branch-attendance',
              'page': 1,
              'page_size': 50,
              'total': 0,
              'total_pages': 0,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path ==
            '/v1/companies/company-id/attendance/unmapped') {
          return http.Response(
            jsonEncode({
              'events': [],
              'branch_id': 'branch-attendance',
              'page': 1,
              'page_size': 50,
              'total': 0,
              'total_pages': 0,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'error': 'unexpected route'}),
          404,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith(_DashboardSession.new),
            hostProvider.overrideWithValue(
              HostClient(
                Uri.parse('https://server200:8788'),
                client,
                allowLoopbackHttp: false,
              ),
            ),
          ],
          child: MaterialApp(
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: const CompanyDashboardPage(company: company),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(branchRequestStarted, isTrue);
      expect(find.byKey(const ValueKey('dashboard-attendance-entry')),
          findsNothing);

      branchesPending.complete(branchResponse);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dashboard-attendance-entry')),
          findsOneWidget);
      expect(find.text('Employees'), findsNothing);
      expect(find.text('Payroll periods'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('dashboard-attendance-entry')));
      await tester.pumpAndSettle();
      expect(find.byType(AttendancePage), findsOneWidget);
      expect(find.text('Attendance'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hides attendance entry when branch listing fails or has no readable active branch',
    (tester) async {
      Future<void> pumpBranchErrorApp(MockClient client) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionProvider.overrideWith(_DashboardSession.new),
              hostProvider.overrideWithValue(
                HostClient(
                  Uri.parse('https://server200:8788'),
                  client,
                  allowLoopbackHttp: false,
                ),
              ),
            ],
            child: MaterialApp(
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: const CompanyDashboardPage(company: company),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('dashboard-attendance-entry')),
            findsNothing);
      }

      final forbiddenDashboard = (request) async {
        if (request.url.path == '/v1/companies/company-id/dashboard') {
          return http.Response(
            jsonEncode({'error': 'forbidden'}),
            403,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'error': 'unavailable'}),
          500,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      };
      final branchListErrorClient = MockClient(forbiddenDashboard);
      await pumpBranchErrorApp(branchListErrorClient);
      await branchListErrorClient.close();

      final branchListNoReaderClient = MockClient((request) async {
        if (request.url.path == '/v1/companies/company-id/dashboard') {
          return http.Response(
            jsonEncode({'error': 'forbidden'}),
            403,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path == '/v1/companies/company-id/branches') {
          return http.Response(
            jsonEncode({
              'can_manage': false,
              'branches': [
                {
                  'id': 'branch-archived',
                  'code': 'OLD1',
                  'version': 2,
                  'archived': true,
                  'name_ar': 'فرع قديم',
                  'name_en': 'Archived branch',
                  'name_fr': 'Ancienne succursale',
                  'can_read_attendance': true,
                  'can_manage_attendance': true,
                },
                {
                  'id': 'branch-no-attendance',
                  'code': 'BA02',
                  'version': 1,
                  'archived': false,
                  'name_ar': 'فرع بلا حضور',
                  'name_en': 'Branch without attendance access',
                  'name_fr': 'Succursale sans accès présence',
                  'can_read_attendance': false,
                  'can_manage_attendance': false,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'error': 'unexpected route'}),
          404,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      await pumpBranchErrorApp(branchListNoReaderClient);
      await branchListNoReaderClient.close();
    },
  );

  testWidgets(
    'hides training catalog entry from enroll-only and attendance-only actors',
    (tester) async {
      for (final role in const ['enroll', 'attendance']) {
        final client = MockClient((request) async {
          if (request.url.path == '/v1/companies/company-id/dashboard') {
            return http.Response(
              jsonEncode({
                'employees': {'active': 0, 'suspended': 0, 'terminated': 0},
                'permissions': {
                  'employees': false,
                  'branches': false,
                  'organization': false,
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (request.url.path ==
              '/v1/companies/company-id/training/providers') {
            return http.Response(
              jsonEncode({'error': 'forbidden', 'role': role}),
              403,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (request.url.path ==
              '/v1/companies/company-id/training/sessions') {
            return http.Response(
              jsonEncode({
                'sessions': [],
                'capabilities': {
                  'can_read': false,
                  'can_manage': false,
                  'can_enroll': role == 'enroll',
                  'can_record_attendance': role == 'attendance',
                  'can_review': false,
                  'can_export': false,
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(
            jsonEncode({'error': 'unexpected route'}),
            404,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionProvider.overrideWith(_DashboardSession.new),
              hostProvider.overrideWithValue(
                HostClient(
                  Uri.parse('https://server200:8788'),
                  client,
                  allowLoopbackHttp: false,
                ),
              ),
            ],
            child: MaterialApp(
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: const CompanyDashboardPage(company: company),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('dashboard-training-catalog-entry')),
          findsNothing,
          reason: '$role capability cannot open the catalog',
        );
        expect(
          find.byKey(const ValueKey('dashboard-training-sessions-entry')),
          findsOneWidget,
          reason: '$role capability can view the session schedule',
        );
      }
    },
  );

  testWidgets(
    'branch-scoped instructor reader can open catalog when provider list is forbidden',
    (tester) async {
      final client = MockClient((request) async {
        if (request.url.path == '/v1/companies/company-id/dashboard') {
          return http.Response(
            jsonEncode({
              'employees': {'active': 0, 'suspended': 0, 'terminated': 0},
              'permissions': {
                'employees': false,
                'branches': false,
                'organization': false,
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path ==
            '/v1/companies/company-id/training/providers') {
          return http.Response(
            jsonEncode({'error': 'forbidden'}),
            403,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path ==
            '/v1/companies/company-id/training/courses') {
          return http.Response(
            jsonEncode({'error': 'forbidden'}),
            403,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (request.url.path ==
            '/v1/companies/company-id/training/instructors') {
          return http.Response(
            jsonEncode({
              'instructors': [],
              'capabilities': {
                'can_read': true,
                'can_manage': false,
                'can_review': false,
                'can_export': false,
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'error': 'unexpected route'}),
          404,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith(_DashboardSession.new),
            hostProvider.overrideWithValue(
              HostClient(
                Uri.parse('https://server200:8788'),
                client,
                allowLoopbackHttp: false,
              ),
            ),
          ],
          child: MaterialApp(
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: const CompanyDashboardPage(company: company),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('dashboard-training-catalog-entry')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('dashboard-training-catalog-entry')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-instructors-tab')));
      await tester.pumpAndSettle();
      expect(find.text('No instructors are in this scope.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
