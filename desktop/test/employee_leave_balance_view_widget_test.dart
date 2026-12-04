import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_profile_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _LeaveBalanceSession extends SessionController {
  @override
  String? build() => 'leave-balance-test-session';
}

const _leaveBalanceCompany = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
});

const _leaveBalanceEmployee = EmployeeRecord(
  id: 'employee-id',
  employeeNo: 'EMP-BALANCE',
  status: 'active',
  hireDate: '2024-01-01',
  version: 1,
);

Future<void> _pumpEmployeeProfile(
  WidgetTester tester,
  http.Client client, {
  required bool canReadSensitive,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_LeaveBalanceSession.new),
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
          body: EmployeeProfileDialog(
            company: _leaveBalanceCompany,
            employee: _leaveBalanceEmployee,
            canReadSensitive: canReadSensitive,
          ),
        ),
      ),
    ),
  );
}

Future<void> _openLeaveBalanceTab(WidgetTester tester) async {
  final tab = find.text('Leave Balance');
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

Future<void> _selectTypeAndCurrentDate(WidgetTester tester, String type) async {
  await tester.tap(
    find.byKey(const ValueKey('employee-leave-balance-type')),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(type).last);
  await tester.pumpAndSettle();
  await tester.tap(
    find.byKey(const ValueKey('employee-leave-balance-as-of')),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'balance GET sends explicit type and date, preserves decimal, and clears on unresolved response',
    (tester) async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.headers['authorization'], 'Bearer leave-balance-test-session');
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/leave-balances',
        );
        requests.add(request.url);
        final type = request.url.queryParameters['leave_type'];
        final asOf = request.url.queryParameters['as_of'];
        expect(asOf, matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
        if (type == 'annual') {
          return http.Response(
            jsonEncode({
              'leave_type': 'annual',
              'as_of': asOf,
              'balance': '7.125',
              'unit': 'days',
              'ledger_version': 4,
              'policy_version': 2,
              'policy_effective_from': '2026-01-01',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(type, 'sick');
        return http.Response(
          jsonEncode({'error': 'leave_balance_unresolved'}),
          409,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);

      await _pumpEmployeeProfile(
        tester,
        client,
        canReadSensitive: true,
      );
      await _openLeaveBalanceTab(tester);
      await _selectTypeAndCurrentDate(tester, 'Annual');
      await tester.tap(
        find.byKey(const ValueKey('employee-leave-balance-load')),
      );
      await tester.pumpAndSettle();

      expect(requests, hasLength(1));
      expect(requests.single.queryParameters.keys.toSet(), {
        'leave_type',
        'as_of',
      });
      expect(requests.single.queryParameters['leave_type'], 'annual');
      expect(find.byKey(const ValueKey('employee-leave-balance-value')),
          findsOneWidget);
      expect(find.text('7.125'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('employee-leave-balance-type')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sick').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('employee-leave-balance-result')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey('employee-leave-balance-load')),
      );
      await tester.pumpAndSettle();

      expect(requests, hasLength(2));
      expect(requests.last.queryParameters['leave_type'], 'sick');
      expect(
        find.text(
          'No unique applicable policy was found or eligibility history could not be resolved. No balance is shown.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('employee-leave-balance-result')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('employee-leave-balance-value')),
        findsNothing,
      );
    },
  );

  testWidgets('balance tab requires sensitive read access', (tester) async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await _pumpEmployeeProfile(
      tester,
      client,
      canReadSensitive: false,
    );
    await _openLeaveBalanceTab(tester);

    expect(
      find.byKey(const ValueKey('employee-leave-balance-load')),
      findsNothing,
    );
    expect(requests, 0);
  });
}
