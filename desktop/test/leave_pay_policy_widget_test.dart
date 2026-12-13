import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/leave_calendar.dart';
import 'package:hrpro_desktop/presentation/leave_pay_policy_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _PolicyTestSession extends SessionController {
  @override
  String? build() => 'leave-policy-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  }, canManage: true);

  testWidgets('saves and reloads an explicit employer leave-pay policy', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var savedPolicy = false;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer leave-policy-test-session',
      );
      expect(request.url.path, '/v1/companies/company-id/leaves/pay-policies');
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'policies': savedPolicy
                ? [
                    {
                      'id': 'synthetic-policy-id',
                      'leave_type': 'annual',
                      'paid_basis_points': 8050,
                      'unit_basis': 'scheduled_work_day',
                      'units_per_payroll_period': 22,
                      'effective_from': request.url.queryParameters['on'],
                    },
                  ]
                : [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['leave_type'], 'annual');
      expect(body['paid_basis_points'], 8050);
      expect(body['unit_basis'], 'scheduled_work_day');
      expect(body['units_per_payroll_period'], 22);
      expect(request.headers['x-operation-id'], isNotEmpty);
      savedPolicy = true;
      return http.Response(
        jsonEncode({
          'policy': {'id': 'synthetic-policy-id'},
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_PolicyTestSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const LeavePayPolicyPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('leave-pay-policy-type')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('leave-pay-policy-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annual').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('leave-pay-policy-paid-percent')),
      '80.50',
    );
    await tester.tap(find.byKey(const ValueKey('leave-pay-policy-unit-basis')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scheduled workdays').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('leave-pay-policy-period-units')),
      '22',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('leave-pay-policy-save')),
    );
    await tester.tap(find.byKey(const ValueKey('leave-pay-policy-save')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(savedPolicy, isTrue);
    expect(find.textContaining('80.5%'), findsOneWidget);
    expect(find.textContaining('22'), findsWidgets);
  });

  testWidgets('rejects values outside percentage and period-unit bounds', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var postCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      postCount++;
      return http.Response('{}', 201);
    });
    addTearDown(client.close);

    await _pumpPolicyPage(tester, company, client);
    await tester.pumpAndSettle();
    await _fillPolicyForm(tester, paidPercent: '100.01', units: '1001');
    await tester.tap(find.byKey(const ValueKey('leave-pay-policy-save')));
    await tester.pumpAndSettle();

    expect(
      find.text('Enter a valid percentage from 0 to 100'),
      findsOneWidget,
    );
    expect(find.text('Enter a number from 1 to 1000'), findsOneWidget);
    expect(postCount, 0);
  });

  testWidgets('accepts numeric policy endpoints 0/100 and 1/1000', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final posts = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      posts.add(jsonDecode(request.body) as Map<String, dynamic>);
      return http.Response(
        jsonEncode({'policy': {'id': 'synthetic-policy'}}),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpPolicyPage(tester, company, client);
    await tester.pumpAndSettle();
    for (final (percent, units) in [('0', '1'), ('100', '1000')]) {
      await _fillPolicyForm(tester, paidPercent: percent, units: units);
      await tester.ensureVisible(
        find.byKey(const ValueKey('leave-pay-policy-save')),
      );
      await tester.tap(find.byKey(const ValueKey('leave-pay-policy-save')));
      await tester.pumpAndSettle();
    }

    expect(posts, hasLength(2));
    expect(posts[0]['paid_basis_points'], 0);
    expect(posts[0]['units_per_payroll_period'], 1);
    expect(posts[1]['paid_basis_points'], 10000);
    expect(posts[1]['units_per_payroll_period'], 1000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('limits effective-date picker to supported calendar bounds', (
    tester,
  ) async {
    final client = MockClient((_) async => http.Response(
      jsonEncode({'policies': []}),
      200,
      headers: {'content-type': 'application/json'},
    ));
    addTearDown(client.close);

    await _pumpPolicyPage(tester, company, client);
    await tester.pumpAndSettle();
    final dateField = tester.widget<TextFormField>(
      find.byKey(const ValueKey('leave-pay-policy-effective-date')),
    );
    expect(dateField.readOnly, isTrue);
    await tester.ensureVisible(
      find.byKey(const ValueKey('leave-pay-policy-effective-date')),
    );
    await tester.tap(
      find.byKey(const ValueKey('leave-pay-policy-effective-date')),
    );
    await tester.pumpAndSettle();

    final picker = tester.widget<CalendarDatePicker>(
      find.byType(CalendarDatePicker),
    );
    expect(picker.firstDate, DateTime(2000));
    expect(picker.lastDate, DateTime(2100));
  });

  testWidgets('shows load failure and then an empty effective-date state', (
    tester,
  ) async {
    var getCount = 0;
    final client = MockClient((request) async {
      getCount++;
      if (getCount == 1) return http.Response('{}', 503);
      return http.Response(
        jsonEncode({'policies': []}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpPolicyPage(tester, company, client);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Could not load leave policies. Check sensitive-data access.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(
      find.text('No policies are effective on this date.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Could not load leave policies. Check sensitive-data access.',
      ),
      findsNothing,
    );
    expect(getCount, 2);
  });

  testWidgets('shows a generic localized save failure without leaking details', (
    tester,
  ) async {
    var postCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      postCount++;
      expect(request.headers['x-operation-id'], isNotEmpty);
      return http.Response(
        jsonEncode({'error': 'synthetic_database_detail'}),
        403,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpPolicyPage(tester, company, client);
    await tester.pumpAndSettle();
    await _fillPolicyForm(tester, paidPercent: '80.50', units: '22');
    await tester.ensureVisible(
      find.byKey(const ValueKey('leave-pay-policy-save')),
    );
    await tester.tap(find.byKey(const ValueKey('leave-pay-policy-save')));
    await tester.pumpAndSettle();

    expect(postCount, 1);
    expect(
      find.text(
        'Could not save the policy. Check manager access and the effective date.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('synthetic_database_detail'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows no pay-policy navigation to a read-only company actor', (
    tester,
  ) async {
    const readOnlyCompany = Company('company-id', 'LB01', {
      'ar': 'شركة اختبار',
      'en': 'Test company',
      'fr': 'Société test',
    });
    final client = MockClient((request) async {
      expect(request.url.path, '/v1/companies/company-id/leaves/calendar');
      return http.Response(
        jsonEncode({
          'days': [],
          'events': [],
          'holidays': [],
          'page': 1,
          'total': 0,
          'total_pages': 1,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpPolicyPage(
      tester,
      readOnlyCompany,
      client,
      home: LeaveCalendarPage(
        company: readOnlyCompany,
        initialMonth: DateTime(2035, 6, 15),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('leave-calendar-pay-policies')),
      findsNothing,
    );
    expect(find.byTooltip('Leave pay policies'), findsNothing);
  });

  testWidgets('renders French policy labels and empty state', (tester) async {
    final client = MockClient((_) async => http.Response(
      jsonEncode({'policies': []}),
      200,
      headers: {'content-type': 'application/json'},
    ));
    addTearDown(client.close);

    await _pumpPolicyPage(tester, company, client, locale: const Locale('fr'));
    await tester.pumpAndSettle();

    expect(find.text('Règles de rémunération des congés'), findsOneWidget);
    expect(find.text('Aucune règle en vigueur à cette date.'), findsOneWidget);
    expect(
      Directionality.of(
        tester.element(find.text('Règles de rémunération des congés')),
      ),
      TextDirection.ltr,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders Arabic policy labels in right-to-left direction', (
    tester,
  ) async {
    final client = MockClient((_) async => http.Response(
      jsonEncode({'policies': []}),
      200,
      headers: {'content-type': 'application/json'},
    ));
    addTearDown(client.close);

    await _pumpPolicyPage(tester, company, client, locale: const Locale('ar'));
    await tester.pumpAndSettle();

    const title = 'سياسات أجر الإجازات';
    expect(find.text(title), findsOneWidget);
    expect(find.text('لا توجد سياسات سارية لهذا التاريخ.'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text(title))),
      TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpPolicyPage(
  WidgetTester tester,
  Company company,
  http.Client client, {
  Locale locale = const Locale('en'),
  Widget? home,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_PolicyTestSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://server200:8788'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home ?? LeavePayPolicyPage(company: company),
      ),
    ),
  );
}

Future<void> _fillPolicyForm(
  WidgetTester tester, {
  required String paidPercent,
  required String units,
}) async {
  await tester.ensureVisible(
    find.byKey(const ValueKey('leave-pay-policy-type')),
  );
  await tester.tap(find.byKey(const ValueKey('leave-pay-policy-type')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Annual').last);
  await tester.pumpAndSettle();
  await tester.ensureVisible(
    find.byKey(const ValueKey('leave-pay-policy-paid-percent')),
  );
  await tester.enterText(
    find.byKey(const ValueKey('leave-pay-policy-paid-percent')),
    paidPercent,
  );
  await tester.ensureVisible(
    find.byKey(const ValueKey('leave-pay-policy-unit-basis')),
  );
  await tester.tap(find.byKey(const ValueKey('leave-pay-policy-unit-basis')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Scheduled workdays').last);
  await tester.pumpAndSettle();
  await tester.ensureVisible(
    find.byKey(const ValueKey('leave-pay-policy-period-units')),
  );
  await tester.enterText(
    find.byKey(const ValueKey('leave-pay-policy-period-units')),
    units,
  );
}
