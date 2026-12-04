import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/leave_balance_policy_page.dart';
import 'package:hrpro_desktop/presentation/leave_calendar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _LeaveBalancePolicySession extends SessionController {
  @override
  String? build() => 'leave-balance-policy-test-session';
}

const _company = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
}, canManageEmployees: true, canReadSensitive: true);

const _managerCompany = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
}, canManage: true, canManageEmployees: true, canReadSensitive: true);

const _companyManageOnly = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
}, canManage: true, canManageEmployees: true);

const _readOnlyCompany = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
}, canReadSensitive: true);

http.Response _json(Object body, {int status = 200}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<void> _pumpPolicyPage(
  WidgetTester tester,
  MockClient client, {
  Locale locale = const Locale('en'),
  Company company = _company,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_LeaveBalancePolicySession.new),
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
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: LeaveBalancePolicyPage(company: company),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpCalendar(
  WidgetTester tester,
  MockClient client, {
  required Company company,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_LeaveBalancePolicySession.new),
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
        home: LeaveCalendarPage(
          company: company,
          initialMonth: DateTime(2035, 6, 15),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('rejects malformed or non-object JSON before submitting', (
    tester,
  ) async {
    var postCalls = 0;
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        postCalls++;
        return _json({'policy': <String, dynamic>{}}, status: 201);
      }
      return _json({'policies': []});
    });
    addTearDown(client.close);
    await _pumpPolicyPage(tester, client);

    await tester.tap(find.byKey(const ValueKey('leave-balance-policy-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annual').last);
    await tester.pumpAndSettle();
    final configuration = find.byKey(
      const ValueKey('leave-balance-policy-configuration'),
    );
    final save = find.byKey(const ValueKey('leave-balance-policy-save'));
    for (final invalid in ['{', '[]', 'null', '"value"', '1']) {
      await tester.enterText(configuration, invalid);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid JSON object.'), findsOneWidget);
      expect(postCalls, 0);
    }
    await tester.enterText(configuration, '{"opaque":true}');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Select an effective date.'), findsOneWidget);
    expect(postCalls, 0);
  });

  testWidgets('filters immutable version history and retries the same request', (
    tester,
  ) async {
    final getQueries = <Map<String, String>>[];
    final requestIds = <String>[];
    final requestBodies = <Map<String, dynamic>>[];
    var postCalls = 0;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer leave-balance-policy-test-session',
      );
      if (request.method == 'GET') {
        getQueries.add(request.url.queryParameters);
        return _json({
          'policies': [
            {
              'id': 'annual-policy-v2',
              'leave_type': 'annual',
              'version': 2,
              'effective_from': '2035-01-01',
              'configuration': {'carry_forward': false},
              'created_by': 'synthetic-admin',
              'created_at': '2034-12-01T10:00:00Z',
            },
          ],
        });
      }
      expect(request.url.path, '/v1/companies/company-id/leaves/balance-policies');
      expect(request.url.queryParameters, isEmpty);
      expect(request.headers['x-operation-id'], isNotEmpty);
      requestIds.add(request.headers['x-operation-id']!);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      requestBodies.add(body);
      postCalls++;
      if (postCalls < 3) return _json({'error': 'synthetic_unavailable'}, status: 500);
      return _json({
        'policy': {
          'id': 'created-policy',
          'leave_type': body['leave_type'],
          'version': 3,
          'effective_from': body['effective_from'],
          'configuration': body['configuration'],
        },
      }, status: 201);
    });
    addTearDown(client.close);
    await _pumpPolicyPage(tester, client);

    expect(getQueries, [<String, String>{}]);
    expect(find.byKey(const ValueKey('leave-balance-policy-annual-policy-v2')), findsOneWidget);
    expect(find.textContaining('v2'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('leave-balance-policy-history-filter')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sick').last);
    await tester.pumpAndSettle();
    expect(getQueries.last, {'leave_type': 'sick'});

    await tester.tap(find.byKey(const ValueKey('leave-balance-policy-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annual').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('leave-balance-policy-configuration')),
      '{"opaque":{"enabled":true}}',
    );
    await tester.tap(
      find.byKey(const ValueKey('leave-balance-policy-effective-date')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('leave-balance-policy-save'));
    await tester.tap(save);
    await tester.pumpAndSettle();
    final originalEffectiveFrom = requestBodies.first['effective_from'];
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('leave-balance-policy-configuration')),
      '{"opaque":{"enabled":false}}',
    );
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(postCalls, 3);
    expect(requestIds[0], requestIds[1]);
    expect(requestIds[2], isNot(requestIds[1]));
    expect(requestBodies[1], requestBodies[0]);
    expect(requestBodies[0], {
      'leave_type': 'annual',
      'effective_from': originalEffectiveFrom,
      'configuration': {'opaque': {'enabled': true}},
    });
    expect(requestBodies[2]['configuration'], {
      'opaque': {'enabled': false},
    });
  });

  testWidgets('shows policy history only with sensitive access and gates writes', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path == '/v1/companies/company-id/leaves/calendar') {
        return _json({
          'days': [],
          'events': [],
          'holidays': [],
          'page': 1,
          'total': 0,
          'total_pages': 1,
        });
      }
      expect(
        request.url.path,
        '/v1/companies/company-id/leaves/balance-policies',
      );
      return _json({'policies': []});
    });
    addTearDown(client.close);
    await _pumpCalendar(tester, client, company: _companyManageOnly);
    expect(
      find.byKey(const ValueKey('leave-calendar-balance-policies')),
      findsNothing,
    );

    await _pumpCalendar(tester, client, company: _readOnlyCompany);
    expect(
      find.byKey(const ValueKey('leave-calendar-balance-policies')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('leave-calendar-balance-policies')),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('view policy history'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('leave-balance-policy-save')), findsNothing);

    await _pumpCalendar(tester, client, company: _managerCompany);
    expect(
      find.byKey(const ValueKey('leave-calendar-balance-policies')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('leave-calendar-balance-policies')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Leave balance policies'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('leave-balance-policy-save')),
      findsOneWidget,
    );
  });
}
