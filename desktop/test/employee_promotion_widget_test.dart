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
    var getCount = 0;
    var postCount = 0;
    Map<String, dynamic>? submitted;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer promotion-test-session');
      if (request.method == 'GET') {
        getCount++;
        return _json({
          'promotions': getCount == 1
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
    expect(getCount, 1);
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
    expect(getCount, 2);
    expect(find.text('Promotion recorded'), findsOneWidget);
    expect(
      find.textContaining(
        'Operations Coordinator  →  Synthetic Operations Manager',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
