import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_compensation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _CompensationSession extends SessionController {
  @override
  String? build() => 'compensation-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });
  const employee = EmployeeRecord(
    id: 'employee-id',
    employeeNo: 'EMP-TEST',
    status: 'active',
    hireDate: '2024-01-01',
    version: 5,
  );

  testWidgets('saves an effective-dated split LBP/USD salary', (tester) async {
    Map<String, dynamic>? sent;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer compensation-test-session',
      );
      if (request.method == 'GET') {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/compensation',
        );
        return http.Response(
          jsonEncode({'history': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/compensation',
      );
      expect(request.headers['if-match'], '5');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'compensation': {
            'effective_from': sent!['effective_from'],
            'revision': 1,
            'employee_version': 6,
            'salary': sent!['salary'],
          },
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_CompensationSession.new),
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
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showDialog<bool>(
                    context: context,
                    builder: (_) => const EmployeeCompensationDialog(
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
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('salary-base-lbp')),
      '150000000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('salary-base-usd')),
      '300',
    );
    await tester.enterText(
      find.byKey(const ValueKey('salary-transport-usd')),
      '25',
    );
    await tester.enterText(find.byKey(const ValueKey('salary-food-usd')), '4');
    await tester.enterText(
      find.byKey(const ValueKey('salary-housing-usd')),
      '9',
    );
    await tester.enterText(
      find.byKey(const ValueKey('salary-responsibility-usd')),
      '15',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('salary-transport-basis')),
    );
    await tester.tap(find.byKey(const ValueKey('salary-transport-basis')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Per attended workday').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('salary-responsibility-basis')),
    );
    await tester.tap(find.byKey(const ValueKey('salary-responsibility-basis')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Per attended workday').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('salary-housing-basis')),
    );
    await tester.tap(find.byKey(const ValueKey('salary-housing-basis')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Per attended workday').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('salary-food-basis')));
    await tester.tap(find.byKey(const ValueKey('salary-food-basis')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Per attended workday').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save change'));
    await tester.pumpAndSettle();

    expect(sent?['salary']['pay_basis'], 'monthly');
    expect(sent?['salary']['transport_basis'], 'per_workday');
    expect(sent?['salary']['food_basis'], 'per_workday');
    expect(sent?['salary']['housing_basis'], 'per_workday');
    expect(sent?['salary']['responsibility_basis'], 'per_workday');
    expect(sent?['salary']['base_lbp'], 150000000);
    expect(sent?['salary']['base_usd'], 300);
    expect(sent?['salary']['transport_usd'], 25);
    expect(sent?['salary']['food_usd'], 4);
    expect(sent?['salary']['housing_usd'], 9);
    expect(sent?['salary']['responsibility_usd'], 15);
    expect(sent?['effective_from'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(tester.takeException(), isNull);
  });
}
