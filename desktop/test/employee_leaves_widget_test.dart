import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_leaves.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _LeaveSession extends SessionController {
  @override
  String? build() => 'leave-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  testWidgets('manager approves a pending leave after confirmation', (
    tester,
  ) async {
    var approved = false;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': 'employee-id',
                'employee_no': 'EMP-TEST',
                'status': 'active',
                'hire_date': '2024-01-01',
                'version': 5,
                'personal': null,
              },
            ],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'leaves': [
              {
                'id': 'leave-id',
                'leave_type': 'annual',
                'starts_on': '2032-04-01',
                'ends_on': '2032-04-03',
                'status': approved ? 'approved' : 'pending',
                'version': approved ? 2 : 1,
                'details': {'note': 'Synthetic note'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/leaves/leave-id/status',
      );
      expect(request.headers['if-match'], '1');
      expect(jsonDecode(request.body), {'status': 'approved'});
      approved = true;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_LeaveSession.new),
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
          home: const EmployeeLeavesPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pending'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve').last);
    await tester.pumpAndSettle();

    expect(approved, isTrue);
    expect(find.text('Approved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
