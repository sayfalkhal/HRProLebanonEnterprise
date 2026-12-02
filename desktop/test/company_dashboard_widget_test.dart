import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/company_dashboard.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _DashboardSession extends SessionController {
  @override
  String? build() => 'dashboard-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  testWidgets(
    'shows real scoped metrics and uses Arabic RTL on a small screen',
    (tester) async {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/v1/companies/company-id/dashboard');
        expect(
          request.headers['authorization'],
          'Bearer dashboard-test-session',
        );
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'employees': {
                'active': 4,
                'suspended': 1,
                'terminated': 2,
                'hired_this_month': 1,
              },
              'branches': 2,
              'organization_units': {
                'department': 2,
                'section': 1,
                'team': 1,
                'cost_center': 0,
              },
              'permissions': {
                'employees': true,
                'branches': true,
                'organization': true,
              },
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      await tester.binding.setSurfaceSize(const Size(512, 384));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith(_DashboardSession.new),
            hostProvider.overrideWithValue(
              HostClient(
                Uri.parse('https://server200:8788'),
                client,
                allowLoopbackHttp: false,
              ),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: const CompanyDashboardPage(company: company),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('لوحة التحكم'), findsOneWidget);
      expect(find.text('شركة اختبار · LB01'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('4'), findsNWidgets(2));
      expect(find.text('الفروع'), findsNWidgets(2));
      expect(find.text('الموظفون'), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.text('لوحة التحكم'))),
        TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
