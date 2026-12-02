import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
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
}
