import 'dart:async';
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

class _OrganizationSession extends SessionController {
  @override
  String? build() => 'organization-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  Future<void> pumpDashboard(
    WidgetTester tester,
    http.Client client,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_OrganizationSession.new),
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
          home: const CompanyDashboardPage(company: company),
        ),
      ),
    );
  }

  http.Response forbidden() => http.Response(
    jsonEncode({'error': 'forbidden'}),
    403,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response organizationDirectory({
    List<Map<String, Object?>> branches = const [],
    List<Map<String, Object?>> units = const [],
    bool canManage = false,
  }) => http.Response(
    jsonEncode({
      'organization_units': units,
      'branches': branches,
      'can_manage': canManage,
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Map<String, Object?> activeBranch() => {
    'id': 'branch-active',
    'code': 'ACTIVE',
    'name_ar': 'فرع نشط',
    'name_en': 'Active branch',
    'name_fr': 'Succursale active',
  };

  Map<String, Object?> branchUnit() => {
    'id': 'unit-id',
    'kind': 'department',
    'code': 'HR',
    'name_ar': 'الموارد البشرية',
    'name_en': 'Human resources',
    'name_fr': 'Ressources humaines',
    'version': 1,
    'depth': 0,
    'parent_id': null,
    'parent_code': null,
    'branch_id': 'branch-active',
    'branch_code': 'ACTIVE',
    'archived': false,
  };

  testWidgets(
    'branch organization reader opens the read-only directory without dashboard aggregates',
    (tester) async {
      final client = MockClient((request) async {
        if (request.url.path == '/v1/companies/company-id/dashboard') {
          return forbidden();
        }
        if (request.url.path ==
            '/v1/companies/company-id/organization-units') {
          return organizationDirectory(
            branches: [activeBranch()],
            units: [branchUnit()],
          );
        }
        fail('Unexpected request: ${request.method} ${request.url.path}');
      });
      addTearDown(client.close);

      await pumpDashboard(tester, client);
      await tester.pumpAndSettle();

      expect(find.text('Organization'), findsOneWidget);
      expect(
        find.text('No dashboard metrics are available for your account.'),
        findsNothing,
      );
      expect(find.text('Active'), findsNothing);

      await tester.tap(find.text('Organization'));
      await tester.pumpAndSettle();

      expect(find.text('Organization structure'), findsOneWidget);
      expect(find.text('Human resources · Department'), findsOneWidget);
      expect(find.text('Add unit'), findsNothing);
      expect(find.byIcon(Icons.more_vert), findsNothing);
    },
  );

  testWidgets('organization entry stays hidden while branch capability loads', (
    tester,
  ) async {
    final directory = Completer<http.Response>();
    final directoryRequested = Completer<void>();
    final client = MockClient((request) async {
      if (request.url.path == '/v1/companies/company-id/dashboard') {
        return forbidden();
      }
      if (request.url.path ==
          '/v1/companies/company-id/organization-units') {
        if (!directoryRequested.isCompleted) directoryRequested.complete();
        return directory.future;
      }
      fail('Unexpected request: ${request.method} ${request.url.path}');
    });
    addTearDown(client.close);

    await pumpDashboard(tester, client);
    await tester.pump();
    await directoryRequested.future;
    await tester.pump();

    expect(find.text('Organization'), findsNothing);

    directory.complete(organizationDirectory(branches: [activeBranch()]));
    await tester.pumpAndSettle();
    expect(find.text('Organization'), findsOneWidget);
  });

  testWidgets('organization entry stays hidden with no readable active branch', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path == '/v1/companies/company-id/dashboard') {
        return forbidden();
      }
      if (request.url.path ==
          '/v1/companies/company-id/organization-units') {
        return organizationDirectory();
      }
      fail('Unexpected request: ${request.method} ${request.url.path}');
    });
    addTearDown(client.close);

    await pumpDashboard(tester, client);
    await tester.pumpAndSettle();
    expect(find.text('Organization'), findsNothing);
  });

  testWidgets('organization entry stays hidden when capability loading errors', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path == '/v1/companies/company-id/dashboard') {
        return forbidden();
      }
      if (request.url.path ==
          '/v1/companies/company-id/organization-units') {
        return http.Response(
          jsonEncode({'error': 'unavailable'}),
          500,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      fail('Unexpected request: ${request.method} ${request.url.path}');
    });
    addTearDown(client.close);

    await pumpDashboard(tester, client);
    await tester.pumpAndSettle();
    expect(find.text('Organization'), findsNothing);
  });

  testWidgets('organization entry stays hidden for archived-only branch grants', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path == '/v1/companies/company-id/dashboard') {
        return forbidden();
      }
      if (request.url.path ==
          '/v1/companies/company-id/organization-units') {
        // The API rejects the directory when the actor has no readable active
        // branch; archived-only branch grants must fail closed the same way.
        return forbidden();
      }
      fail('Unexpected request: ${request.method} ${request.url.path}');
    });
    addTearDown(client.close);

    await pumpDashboard(tester, client);
    await tester.pumpAndSettle();
    expect(find.text('Organization'), findsNothing);
  });
}
