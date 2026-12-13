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

  testWidgets('rejects a payment above balance and shows the next installment', (
    tester,
  ) async {
    var paymentPosted = false;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'loans': [
              {
                'id': 'loan-id',
                'loan_type': 'loan',
                'currency': 'USD',
                'status': 'approved',
                'version': 2,
                'details': {
                  'principal': '100.01',
                  'balance': '40.00',
                  'purpose': 'Equipment',
                  'installments': [
                    {
                      'due_on': '2026-12-15',
                      'amount': '20.00',
                      'remaining': '20.00',
                    },
                    {
                      'due_on': '2027-01-15',
                      'amount': '20.00',
                      'remaining': '20.00',
                    },
                  ],
                  'payments': [],
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      paymentPosted = true;
      return http.Response('{}', 200);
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
    expect(find.textContaining('USD 40.00'), findsOneWidget);
    expect(find.textContaining('2026-12-15 · USD 20.00'), findsOneWidget);
    await tester.tap(find.text('Record off-payroll payment'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '40.01');
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();

    expect(
      find.text('Payment cannot exceed the outstanding balance in this currency.'),
      findsOneWidget,
    );
    expect(paymentPosted, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('allows an exact-balance payment and retains its currency', (
    tester,
  ) async {
    Map<String, dynamic>? payment;
    var listReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        listReads++;
        return http.Response(
          jsonEncode({
            'loans': listReads == 1
                ? [
                    {
                      'id': 'loan-id',
                      'loan_type': 'advance',
                      'currency': 'LBP',
                      'status': 'approved',
                      'version': 3,
                      'details': {
                        'principal': '125.50',
                        'balance': '25.50',
                        'purpose': '',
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
      expect(request.url.path, endsWith('/loans/loan-id/payments'));
      expect(request.headers['if-match'], '3');
      payment = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({'loan': {'id': 'loan-id'}}),
        200,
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
    await tester.tap(find.text('Record off-payroll payment'));
    await tester.pumpAndSettle();
    expect(find.textContaining('LBP 25.50'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, '25.50');
    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();

    expect(payment?['amount'], '25.50');
    expect(payment?['method'], 'cash');
    expect(payment?['paid_on'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(find.text('No loans or advances recorded.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only access cannot submit loan actions', (tester) async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return http.Response(
        jsonEncode({
          'loans': [
            {
              'id': 'loan-id',
              'loan_type': 'advance',
              'currency': 'LBP',
              'status': 'pending',
              'version': 1,
              'details': {
                'principal': '10.00',
                'balance': '10.00',
                'purpose': '',
                'installments': [],
                'payments': [],
              },
            },
          ],
        }),
        200,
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
                      canManage: false,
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

    expect(find.text('Approve request'), findsNothing);
    expect(find.text('Reject request'), findsNothing);
    final requestButton = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('New request'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(requestButton.onPressed, isNull);
    expect(tester.takeException(), isNull);
  });
}
