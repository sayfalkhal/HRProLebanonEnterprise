import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/branch_directory.dart';
import 'package:hrpro_desktop/presentation/organization_directory.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _ArchiveSession extends SessionController {
  @override
  String? build() => 'archive-test-session';
}

http.Response _json(Object data, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const company = Company('company-id', 'EX', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  Widget _app(HostClient client, Widget home) => ProviderScope(
    overrides: [
      sessionProvider.overrideWith(_ArchiveSession.new),
      hostProvider.overrideWithValue(client),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: home,
    ),
  );

  testWidgets(
    'branch archive conflict shows a specific message without retrying or hiding the row',
    (tester) async {
      var listRequests = 0;
      var archiveRequests = 0;
      const branchId = 'branch-id';
      final client = MockClient((request) async {
        expect(
          request.headers['authorization'],
          'Bearer archive-test-session',
        );
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/branches') {
          listRequests++;
          return _json({
            'can_manage': true,
            'branches': [
              {
                'id': branchId,
                'code': 'NORTH',
                'name_ar': 'فرع الشمال',
                'name_en': 'North branch',
                'name_fr': 'Succursale Nord',
                'version': 4,
                'archived': false,
              },
            ],
          }, 200);
        }
        if (request.method == 'DELETE' &&
            request.url.path == '/v1/companies/company-id/branches/$branchId') {
          archiveRequests++;
          expect(request.headers['if-match'], '4');
          expect(
            request.headers['x-operation-id'],
            matches(RegExp(r'^[0-9a-f-]{36}$')),
          );
          return _json({'error': 'branch_has_active_employees'}, 409);
        }
        fail('Unexpected request: ${request.method} ${request.url.path}');
      });
      addTearDown(client.close);

      await tester.pumpWidget(
        _app(
          HostClient(
            Uri.parse('https://server200:8788'),
            client,
            allowLoopbackHttp: false,
          ),
          const BranchDirectory(company),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('North branch'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<bool>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive branch').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Archive branch'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'This branch has active employees assigned. Reassign them before archiving the branch.',
        ),
        findsOneWidget,
      );
      expect(find.text('North branch'), findsOneWidget);
      expect(listRequests, 1);
      expect(archiveRequests, 1);
    },
  );

  testWidgets(
    'organization unit archive conflict shows a specific message without retrying or hiding the row',
    (tester) async {
      var listRequests = 0;
      var archiveRequests = 0;
      const unitId = 'unit-id';
      final client = MockClient((request) async {
        expect(
          request.headers['authorization'],
          'Bearer archive-test-session',
        );
        if (request.method == 'GET' &&
            request.url.path ==
                '/v1/companies/company-id/organization-units') {
          listRequests++;
          return _json({
            'organization_units': [
              {
                'id': unitId,
                'kind': 'department',
                'code': 'FIN',
                'name_ar': 'الإدارة المالية',
                'name_en': 'Finance',
                'name_fr': 'Finances',
                'version': 7,
                'depth': 0,
                'parent_id': null,
                'parent_code': null,
                'branch_id': null,
                'branch_code': null,
                'archived': false,
              },
            ],
            'branches': [],
            'can_manage': true,
          }, 200);
        }
        if (request.method == 'DELETE' &&
            request.url.path ==
                '/v1/companies/company-id/organization-units/$unitId') {
          archiveRequests++;
          expect(request.headers['if-match'], '7');
          expect(
            request.headers['x-operation-id'],
            matches(RegExp(r'^[0-9a-f-]{36}$')),
          );
          return _json(
            {'error': 'organization_unit_has_active_employees'},
            409,
          );
        }
        fail('Unexpected request: ${request.method} ${request.url.path}');
      });
      addTearDown(client.close);

      await tester.pumpWidget(
        _app(
          HostClient(
            Uri.parse('https://server200:8788'),
            client,
            allowLoopbackHttp: false,
          ),
          const OrganizationDirectory(company: company),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Finance · Department'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive unit'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Archive unit'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'This unit has active employees assigned. Reassign them before archiving the unit.',
        ),
        findsOneWidget,
      );
      expect(find.text('Finance · Department'), findsOneWidget);
      expect(listRequests, 1);
      expect(archiveRequests, 1);
    },
  );
}
