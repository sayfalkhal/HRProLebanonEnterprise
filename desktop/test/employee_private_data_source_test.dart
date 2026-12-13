import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_directory.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends SessionController {
  @override
  String? build() => 'employee-private-data-test-session';
}

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة الاختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  Widget app(HostClient client) => ProviderScope(
    overrides: [
      sessionProvider.overrideWith(_SignedIn.new),
      hostProvider.overrideWithValue(client),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: const EmployeeDirectoryPage(company: company),
    ),
  );

  Future<void> open(WidgetTester tester, MockClient client) async {
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      app(
        HostClient(
          Uri.parse('https://server200:8788'),
          client,
          allowLoopbackHttp: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'row-level denial hides private fields and does not request employee history',
    (tester) async {
      var historyReads = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/history')) {
          historyReads++;
          return _json({'history': []}, 200);
        }
        return _json({
          'employees': [
            {
              'id': 'employee-private-row-denied',
              'company_id': company.id,
              'employee_no': 'EMP-PRIVATE-001',
              'status': 'active',
              'hire_date': '2022-01-10',
              'branch_id': null,
              'organization_unit_id': null,
              'version': 1,
              // Deliberately provide private fields to verify the display guard
              // remains effective if an upstream response is over-inclusive.
              'personal': {
                'name_en': 'Synthetic Employee',
                'identity_number': 'PRIVATE-ID-MARKER',
                'phone': 'PRIVATE-PHONE-MARKER',
                'bank_account_number': 'PRIVATE-BANK-MARKER',
              },
              'can_manage': false,
              'can_read_sensitive': false,
            },
          ],
          'branches': [],
          'organization_units': [],
          'can_manage': false,
          'can_read_sensitive': true,
        }, 200);
      });

      await open(tester, client);
      await tester.tap(find.text('EMP-PRIVATE-001'));
      await tester.pumpAndSettle();

      expect(find.text('Sensitive-data access is required to view this tab.'), findsOneWidget);
      expect(find.text('PRIVATE-ID-MARKER'), findsNothing);
      expect(find.text('PRIVATE-PHONE-MARKER'), findsNothing);
      expect(find.text('PRIVATE-BANK-MARKER'), findsNothing);

      final historyTab = find.text('Employee History');
      await tester.ensureVisible(historyTab);
      await tester.tap(historyTab);
      await tester.pumpAndSettle();
      expect(find.text('Sensitive-data access is required to view this tab.'), findsOneWidget);
      expect(historyReads, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('missing private payload keeps profile fields locked', (
    tester,
  ) async {
    var historyReads = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/history')) {
        historyReads++;
        return _json({'history': []}, 200);
      }
      return _json({
        'employees': [
          {
            'id': 'employee-private-payload-missing',
            'company_id': company.id,
            'employee_no': 'EMP-PRIVATE-002',
            'status': 'active',
            'hire_date': '2023-04-02',
            'branch_id': null,
            'organization_unit_id': null,
            'version': 1,
            'personal': null,
            'can_manage': false,
            'can_read_sensitive': true,
          },
        ],
        'branches': [],
        'organization_units': [],
        'can_manage': false,
        'can_read_sensitive': true,
      }, 200);
    });

    await open(tester, client);
    await tester.tap(find.text('EMP-PRIVATE-002'));
    await tester.pumpAndSettle();
    expect(find.text('Sensitive-data access is required to view this tab.'), findsOneWidget);
    expect(find.text('Identity number'), findsNothing);

    final historyTab = find.text('Employee History');
    await tester.ensureVisible(historyTab);
    await tester.tap(historyTab);
    await tester.pumpAndSettle();
    expect(historyReads, 1);
    expect(find.text('No records.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
