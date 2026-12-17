import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

class _BalancePolicyTestSession extends SessionController {
  @override
  String? build() => 'balance-policy-test-session';
}

const _balancePolicyCompany = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
}, canManage: true, canManageEmployees: true, canReadSensitive: true);

http.Response _policies(List<Map<String, dynamic>> rows) => http.Response(
  jsonEncode({'policies': rows}),
  200,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> _policyRow({
  required String id,
  required String leaveType,
  required int version,
  required String effectiveFrom,
  Map<String, dynamic> configuration = const {'opaque': true},
}) => {
  'id': id,
  'leave_type': leaveType,
  'version': version,
  'effective_from': effectiveFrom,
  'configuration': configuration,
  'created_by': 'synthetic-manager',
  'created_at': '2039-01-01T00:00:00Z',
};

Future<void> _pumpBalancePolicyPage(
  WidgetTester tester,
  http.Client client,
  {Company company = _balancePolicyCompany},
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_BalancePolicyTestSession.new),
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
        home: LeaveBalancePolicyPage(company: company),
      ),
    ),
  );
}

Future<void> _selectBalanceHistoryType(
  WidgetTester tester,
  String label,
) async {
  await tester.tap(
    find.byKey(const ValueKey('leave-balance-policy-history-filter')),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pump();
}

Future<void> _fillBalancePolicyForm(
  WidgetTester tester, {
  required String date,
  bool settleAnimations = true,
}) async {
  await tester.tap(
    find.byKey(const ValueKey('leave-balance-policy-type')),
  );
  if (settleAnimations) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.tap(find.text('Annual').last);
  if (settleAnimations) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }

  await tester.ensureVisible(
    find.byKey(const ValueKey('leave-balance-policy-effective-date')),
  );
  await tester.tap(
    find.byKey(const ValueKey('leave-balance-policy-effective-date')),
  );
  if (settleAnimations) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
  final requestedDate = DateTime.parse(date);
  await tester.tap(find.text('${requestedDate.day}').last);
  if (settleAnimations) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }

  await tester.enterText(
    find.byKey(const ValueKey('leave-balance-policy-configuration')),
    '{"opaque":true}',
  );
}

void main() {
  testWidgets('shows loading state before delayed history resolves empty', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    final client = MockClient((request) {
      expect(request.method, 'GET');
      expect(request.url.path, '/v1/companies/company-id/leaves/balance-policies');
      return response.future;
    });
    addTearDown(client.close);

    await _pumpBalancePolicyPage(tester, client);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('No policy versions have been saved.'), findsNothing);

    response.complete(_policies(const []));
    await tester.pumpAndSettle();
    expect(find.text('No policy versions have been saved.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sensitive reader without employee management cannot add versions', (
    tester,
  ) async {
    const sensitiveReaderCompany = Company('company-id', 'LB01', {
      'ar': 'شركة اختبار',
      'en': 'Test company',
      'fr': 'Société test',
    }, canReadSensitive: true);
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return _policies(const []);
    });
    addTearDown(client.close);

    await _pumpBalancePolicyPage(
      tester,
      client,
      company: sensitiveReaderCompany,
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'You can view policy history. Adding a version requires employee management and sensitive-data access.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('leave-balance-policy-type')), findsNothing);
    expect(find.byKey(const ValueKey('leave-balance-policy-save')), findsNothing);
    expect(find.text('No policy versions have been saved.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('calendar hides balance-policy navigation without sensitive read', (
    tester,
  ) async {
    const managerWithoutSensitiveRead = Company('company-id', 'LB01', {
      'ar': 'شركة اختبار',
      'en': 'Test company',
      'fr': 'Société test',
    }, canManage: true, canManageEmployees: true);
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

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_BalancePolicyTestSession.new),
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
          home: LeaveCalendarPage(
            company: managerWithoutSensitiveRead,
            initialMonth: DateTime(2035, 6, 15),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('leave-calendar-balance-policies')),
        findsNothing);
    expect(find.text('Leave calendar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed history refilter clears old rows and suppresses empty state', (
    tester,
  ) async {
    var gets = 0;
    final client = MockClient((request) async {
      gets++;
      if (gets == 1) {
        return _policies([
          _policyRow(
            id: 'visible-old-policy',
            leaveType: 'annual',
            version: 1,
            effectiveFrom: '2040-01-01',
          ),
        ]);
      }
      expect(request.url.queryParameters, {'leave_type': 'annual'});
      return http.Response(
        jsonEncode({'error': 'synthetic_database_detail'}),
        503,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpBalancePolicyPage(tester, client);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('leave-balance-policy-visible-old-policy')),
        findsOneWidget);

    await _selectBalanceHistoryType(tester, 'Annual');
    await tester.pumpAndSettle();
    expect(gets, 2);
    expect(find.text('Could not load leave balance policy versions.'), findsOneWidget);
    expect(find.textContaining('synthetic_database_detail'), findsNothing);
    expect(find.byKey(const ValueKey('leave-balance-policy-visible-old-policy')),
        findsNothing);
    expect(find.text('No policy versions have been saved.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delayed filtered history remains in loading state until complete', (
    tester,
  ) async {
    final annualResponse = Completer<http.Response>();
    var gets = 0;
    final client = MockClient((request) {
      gets++;
      if (gets == 1) {
        return Future.value(
          _policies([
            _policyRow(
              id: 'initial-sick-policy',
              leaveType: 'sick',
              version: 1,
              effectiveFrom: '2040-01-01',
            ),
          ]),
        );
      }
      expect(request.url.queryParameters, {'leave_type': 'annual'});
      return annualResponse.future;
    });
    addTearDown(client.close);

    await _pumpBalancePolicyPage(tester, client);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('leave-balance-policy-initial-sick-policy')),
        findsOneWidget);

    await _selectBalanceHistoryType(tester, 'Annual');
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('No policy versions have been saved.'), findsNothing);
    expect(find.byKey(const ValueKey('leave-balance-policy-initial-sick-policy')),
        findsNothing);
    expect(gets, 2);

    annualResponse.complete(
      _policies([
        _policyRow(
          id: 'filtered-annual-policy',
          leaveType: 'annual',
          version: 1,
          effectiveFrom: '2041-01-01',
        ),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('leave-balance-policy-filtered-annual-policy')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('leave-balance-policy-initial-sick-policy')),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late filtered response cannot replace post-save history rows', (
    tester,
  ) async {
    final delayedFilterResponse = Completer<http.Response>();
    var gets = 0;
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        return http.Response(
          jsonEncode({'policy': {'id': 'saved-policy'}}),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      gets++;
      if (gets == 1) {
        return _policies([
          _policyRow(
            id: 'initial-history-policy',
            leaveType: 'sick',
            version: 1,
            effectiveFrom: '2040-01-01',
          ),
        ]);
      }
      if (gets == 2) {
        expect(request.url.queryParameters, {'leave_type': 'annual'});
        return delayedFilterResponse.future;
      }
      expect(request.url.queryParameters, {'leave_type': 'annual'});
      return _policies([
        _policyRow(
          id: 'newer-post-save-policy',
          leaveType: 'annual',
          version: 2,
          effectiveFrom: '2041-01-01',
        ),
      ]);
    });
    addTearDown(client.close);

    await _pumpBalancePolicyPage(tester, client);
    await tester.pumpAndSettle();
    await _selectBalanceHistoryType(tester, 'Annual');
    await tester.pump();
    expect(gets, 2);

    final today = DateTime.now();
    await _fillBalancePolicyForm(
      tester,
      date: DateTime(today.year, today.month, 10).toIso8601String().substring(0, 10),
      settleAnimations: false,
    );
    await tester.tap(find.byKey(const ValueKey('leave-balance-policy-save')));
    await tester.pumpAndSettle();
    expect(gets, 3);
    expect(
      find.byKey(const ValueKey('leave-balance-policy-newer-post-save-policy')),
      findsOneWidget,
    );

    delayedFilterResponse.complete(
      _policies([
        _policyRow(
          id: 'stale-filter-policy',
          leaveType: 'annual',
          version: 1,
          effectiveFrom: '2040-01-01',
        ),
      ]),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('leave-balance-policy-newer-post-save-policy')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('leave-balance-policy-stale-filter-policy')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ambiguous network retry reuses ID until effective date changes', (
    tester,
  ) async {
    final operationIds = <String>[];
    final postedDates = <String>[];
    var posts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') return _policies(const []);
      posts++;
      operationIds.add(request.headers['x-operation-id']!);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      postedDates.add(body['effective_from'] as String);
      expect(body['leave_type'], 'annual');
      expect(body['configuration'], {'opaque': true});
      if (posts == 1) throw const SocketException('synthetic lost response');
      return http.Response(
        jsonEncode({'policy': _policyRow(
          id: 'saved-policy-$posts',
          leaveType: 'annual',
          version: posts,
          effectiveFrom: body['effective_from'] as String,
          configuration: body['configuration'] as Map<String, dynamic>,
        )}),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpBalancePolicyPage(tester, client);
    await tester.pumpAndSettle();
    final today = DateTime.now();
    final firstDate = DateTime(today.year, today.month, 10);
    final firstDateText = firstDate.toIso8601String().substring(0, 10);
    await _fillBalancePolicyForm(tester, date: firstDateText);
    await tester.ensureVisible(find.byKey(const ValueKey('leave-balance-policy-save')));
    await tester.tap(find.byKey(const ValueKey('leave-balance-policy-save')));
    await tester.pumpAndSettle();
    expect(find.text('Could not save the policy version. Check access and effective date.'),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('leave-balance-policy-save')));
    await tester.pumpAndSettle();
    expect(posts, 2);
    expect(operationIds[1], operationIds[0]);
    expect(postedDates[1], postedDates[0]);

    await tester.enterText(
      find.byKey(const ValueKey('leave-balance-policy-configuration')),
      '{"opaque":true}',
    );
    await tester.tap(find.byKey(const ValueKey('leave-balance-policy-effective-date')));
    await tester.pumpAndSettle();
    final nextDay = DateTime.parse(postedDates.last).day + 1;
    await tester.tap(find.text('$nextDay').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('leave-balance-policy-save')));
    await tester.pumpAndSettle();

    expect(posts, 3);
    expect(postedDates[2], isNot(postedDates[1]));
    expect(operationIds[2], isNot(operationIds[1]));
    expect(tester.takeException(), isNull);
  });

  testWidgets('calendar remains reachable beside balance-policy navigation', (
    tester,
  ) async {
    var calendarReads = 0;
    var policyReads = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/v1/companies/company-id/leaves/calendar') {
        calendarReads++;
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
      }
      expect(
        request.url.path,
        '/v1/companies/company-id/leaves/balance-policies',
      );
      policyReads++;
      return _policies(const []);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_BalancePolicyTestSession.new),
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
          home: LeaveCalendarPage(
            company: _balancePolicyCompany,
            initialMonth: DateTime(2035, 6, 15),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Leave calendar'), findsOneWidget);
    expect(find.byKey(const ValueKey('leave-calendar-balance-policies')),
        findsOneWidget);
    expect(calendarReads, 1);

    await tester.tap(
      find.byKey(const ValueKey('leave-calendar-balance-policies')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Leave balance policies'), findsOneWidget);
    expect(policyReads, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Leave calendar'), findsOneWidget);
    expect(calendarReads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('employee-group selector offers only active company groups', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path ==
          '/v1/companies/company-id/leaves/balance-policies') {
        return _policies(const []);
      }
      expect(request.method, 'GET');
      expect(request.url.path, '/v1/companies/company-id/employee-groups');
      return http.Response(
        jsonEncode({
          'can_manage': true,
          'employee_groups': [
            {
              'id': '10000000-0000-4000-8000-000000000001',
              'company_id': 'company-id',
              'code': 'ACTIVE',
              'name_en': 'Active group',
              'version': 1,
              'archived': false,
            },
            {
              'id': '10000000-0000-4000-8000-000000000002',
              'company_id': 'company-id',
              'code': 'ARCHIVED',
              'name_en': 'Archived group',
              'version': 1,
              'archived': true,
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpBalancePolicyPage(tester, client);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('leave-balance-policy-add-rule')),
    );
    await tester.pumpAndSettle();
    final rule = find.byWidgetPredicate(
      (widget) =>
          widget is Card &&
          widget.key is ValueKey<String> &&
          (widget.key as ValueKey<String>).value.startsWith(
            'leave-balance-rule-',
          ),
    );
    final ruleId =
        (tester.widget<Card>(rule).key as ValueKey<String>).value.substring(
          'leave-balance-rule-'.length,
        );
    final selector = find.byKey(
      ValueKey('leave-balance-rule-selector-$ruleId'),
    );
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employee group').last);
    await tester.pumpAndSettle();

    final groupSelector = find.byKey(
      ValueKey('leave-balance-rule-group-$ruleId'),
    );
    await tester.ensureVisible(groupSelector);
    await tester.tap(groupSelector);
    await tester.pumpAndSettle();
    expect(find.text('Active group'), findsOneWidget);
    expect(find.text('Archived group'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
