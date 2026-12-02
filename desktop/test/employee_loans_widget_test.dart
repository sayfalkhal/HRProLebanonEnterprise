import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_loans.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _LoanSession extends SessionController {
  @override
  String? build() => 'loan-test-session';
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

  testWidgets('records an exact-decimal advance request', (tester) async {
    Map<String, dynamic>? sent;
    var requested = false;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer loan-test-session');
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'loans': requested
                ? [
                    {
                      'id': 'loan-id',
                      'loan_type': 'advance',
                      'currency': 'LBP',
                      'status': 'pending',
                      'version': 1,
                      'details': {
                        'principal': '100.01',
                        'balance': '100.01',
                        'purpose': 'Emergency advance',
                        'installments': [],
                        'payments': [],
                      },
                    },
                  ]
                : [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/loans',
      );
      expect(request.headers['if-match'], '5');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      requested = true;
      return http.Response(
        jsonEncode({
          'loan': {'id': 'loan-id'},
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_LoanSession.new),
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
            body: Center(
              child: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const EmployeeLoansDialog(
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
    await tester.tap(find.text('New request'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '100.01');
    await tester.enterText(find.byType(TextFormField).at(1), '3');
    await tester.enterText(
      find.byType(TextFormField).at(3),
      'Emergency advance',
    );
    await tester.ensureVisible(find.text('Submit for approval'));
    await tester.tap(find.text('Submit for approval'));
    await tester.pumpAndSettle();

    expect(sent?['loan_type'], 'advance');
    expect(sent?['currency'], 'LBP');
    expect(sent?['principal'], '100.01');
    expect(sent?['installment_count'], 3);
    expect(sent?['purpose'], 'Emergency advance');
    expect(sent?['first_due_on'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(find.text('Pending approval'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
