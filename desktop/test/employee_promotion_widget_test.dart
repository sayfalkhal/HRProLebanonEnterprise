import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_promotion.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends SessionController {
  @override
  String? build() => 'promotion-test-session';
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
    version: 3,
    personal: {
      'name_ar': 'موظف اصطناعي',
      'name_en': 'Synthetic Employee',
      'job_title': 'Operations Coordinator',
    },
  );

  testWidgets('promotion confirms the change and refreshes encrypted history', (
    tester,
  ) async {
    var historyGetCount = 0;
    var catalogGetCount = 0;
    var postCount = 0;
    Map<String, dynamic>? submitted;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer promotion-test-session');
      if (request.method == 'GET') {
        if (request.url.path.endsWith('/job-titles')) {
          catalogGetCount++;
          return _json({
            'job_titles': [
              {
                'id': 'title-managed-1',
                'company_id': company.id,
                'code': 'MGR',
                'name_ar': 'مدير',
                'name_en': 'Synthetic Manager',
                'name_fr': 'Gestionnaire synthétique',
                'version': 1,
                'archived': false,
              },
            ],
            'can_manage': true,
          }, 200);
        }
        historyGetCount++;
        return _json({
          'promotions': historyGetCount == 1
              ? <Map<String, dynamic>>[]
              : [
                  {
                    'id': '20000000-0000-4000-a000-000000000001',
                    'effective_from': '2024-10-01',
                    'previous_title': 'Operations Coordinator',
                    'new_title': 'Synthetic Operations Manager',
                    'reason': 'Promotion after annual review',
                    'created_at': '2026-11-30T09:00:00Z',
                  },
                ],
        }, 200);
      }
      expect(request.method, 'POST');
      expect(request.url.path, endsWith('/promotions'));
      expect(request.headers['if-match'], '3');
      expect(
        request.headers['x-operation-id'],
        matches(RegExp(r'^[0-9a-f-]{36}$')),
      );
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      postCount++;
      expect(submitted!.containsKey('job_title_id'), isFalse);
      expect(submitted!.containsKey('salary'), isFalse);
      return _json({
        'promotion': {
          'id': '20000000-0000-4000-a000-000000000001',
          'effective_from': submitted!['effective_from'],
          'employee_version': 4,
        },
      }, 201);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(900, 720));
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
                  builder: (_) => const EmployeePromotionDialog(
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
    expect(historyGetCount, 1);
    expect(catalogGetCount, 1);
    expect(find.text('Operations Coordinator'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('promotion-new-title')),
      'Synthetic Operations Manager',
    );
    await tester.enterText(
      find.byKey(const ValueKey('promotion-reason')),
      'Promotion after annual review',
    );
    await tester.tap(find.text('Review promotion'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic Operations Manager'), findsOneWidget);
    expect(find.text('Promotion after annual review'), findsOneWidget);

    await tester.tap(find.text('Confirm promotion'));
    await tester.pumpAndSettle();

    expect(postCount, 1);
    expect(submitted?['new_title'], 'Synthetic Operations Manager');
    expect(submitted?['reason'], 'Promotion after annual review');
    expect(submitted?.containsKey('job_title_id'), isFalse);
    expect(submitted?.containsKey('salary'), isFalse);
    expect(historyGetCount, 2);
    expect(catalogGetCount, 2);
    expect(find.text('Promotion recorded'), findsOneWidget);
    expect(
      find.textContaining(
        'Operations Coordinator  →  Synthetic Operations Manager',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('managed promotion submits title and salary in one request', (
    tester,
  ) async {
    var historyReads = 0;
    var catalogReads = 0;
    var posts = 0;
    Map<String, dynamic>? submitted;
    Map<String, String>? submittedHeaders;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/job-titles')) {
        catalogReads++;
        return _json({
          'job_titles': [
            {
              'id': 'title-managed-1',
              'company_id': company.id,
              'code': 'MGR',
              'name_ar': 'مدير',
              'name_en': 'Synthetic Manager',
              'name_fr': 'Gestionnaire synthétique',
              'version': 1,
              'archived': false,
            },
          ],
          'can_manage': true,
        }, 200);
      }
      if (request.method == 'GET') {
        historyReads++;
        expect(request.url.path, endsWith('/promotions'));
        return _json({'promotions': <Map<String, dynamic>>[]}, 200);
      }
      expect(request.method, 'POST');
      expect(request.url.path, endsWith('/promotions'));
      expect(request.headers['if-match'], '3');
      expect(
        request.headers['x-operation-id'],
        matches(RegExp(r'^[0-9a-f-]{36}$')),
      );
      submittedHeaders = request.headers;
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      posts++;
      return _json({
        'promotion': {
          'id': 'promotion-atomic-1',
          'effective_from': submitted!['effective_from'],
          'employee_version': 4,
          'title_assignment': {
            'id': 'assignment-atomic-1',
            'job_title_id': 'title-managed-1',
            'code': 'MGR',
            'name_ar': 'مدير',
            'name_en': 'Synthetic Manager',
            'name_fr': 'Gestionnaire synthétique',
            'effective_from': submitted!['effective_from'],
            'employee_version': 4,
          },
          'compensation': {
            'id': 'compensation-atomic-1',
            'effective_from': submitted!['effective_from'],
            'revision': 1,
            'salary': submitted!['salary'],
            'employee_version': 4,
          },
        },
      }, 201);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(900, 720));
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
                  builder: (_) => const EmployeePromotionDialog(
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
    expect(historyReads, 1);
    expect(catalogReads, 1);

    await tester.tap(
      find.byKey(const ValueKey('promotion-managed-title-mode')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('promotion-managed-title')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic Manager · MGR').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('promotion-include-salary')));
    await tester.pumpAndSettle();
    final baseLbp = find.byKey(const ValueKey('promotion-salary-base-lbp'));
    await tester.ensureVisible(baseLbp);
    await tester.enterText(baseLbp, '125000000');
    final baseUsd = find.byKey(const ValueKey('promotion-salary-base-usd'));
    await tester.ensureVisible(baseUsd);
    await tester.enterText(baseUsd, '400');
    final transportUsd =
        find.byKey(const ValueKey('promotion-salary-transport-usd'));
    await tester.ensureVisible(transportUsd);
    await tester.enterText(transportUsd, '30');
    await tester.tap(find.text('Review promotion'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic Manager'), findsOneWidget);
    await tester.tap(find.text('Confirm promotion'));
    await tester.pumpAndSettle();

    expect(posts, 1);
    expect(submitted?['job_title_id'], 'title-managed-1');
    expect(submitted?.containsKey('new_title'), isFalse);
    expect(submitted?['reason'], '');
    expect(
      submitted?['effective_from'],
      matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
    );
    expect(submitted?['salary']['pay_basis'], 'monthly');
    expect(submitted?['salary']['base_lbp'], 125000000.0);
    expect(submitted?['salary']['base_usd'], 400.0);
    expect(submitted?['salary']['transport_usd'], 30.0);
    expect(submitted?['salary']['transport_basis'], 'monthly');
    expect(submittedHeaders?['if-match'], '3');
    expect(
      submittedHeaders?['x-operation-id'],
      matches(RegExp(r'^[0-9a-f-]{36}$')),
    );
    expect(historyReads, 2);
    expect(catalogReads, 2);
    expect(find.text('Promotion recorded'), findsOneWidget);
    expect(
      find.text('The title, promotion, and compensation were saved.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('promotion conflict remains visible and does not report a save', (
    tester,
  ) async {
    var posts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/job-titles')) {
        return _json({'job_titles': <Map<String, dynamic>>[], 'can_manage': true}, 200);
      }
      if (request.method == 'GET') {
        return _json({'promotions': <Map<String, dynamic>>[]}, 200);
      }
      posts++;
      return _json({'error': 'employee_conflict'}, 409);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(900, 720));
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
                  builder: (_) => const EmployeePromotionDialog(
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
    expect(find.byKey(const ValueKey('promotion-new-title')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('promotion-new-title')),
      'Synthetic Manager',
    );
    await tester.tap(find.text('Review promotion'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm promotion'));
    await tester.pumpAndSettle();

    expect(posts, 1);
    expect(
      find.text('The employee record or status changed. Refresh and try again.'),
      findsOneWidget,
    );
    expect(find.text('Promotion recorded'), findsNothing);
    expect(find.text('Synthetic Manager'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
