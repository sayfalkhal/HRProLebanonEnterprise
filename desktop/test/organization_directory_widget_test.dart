import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/organization_directory.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends SessionController {
  @override
  String? build() => 'organization-test-session';
}

http.Response _json(Object value, int code) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const company = Company('company-id', 'CO', {'en': 'Training company'});
  const root = <String, dynamic>{
    'id': 'department-id',
    'kind': 'department',
    'code': 'FIN',
    'name_ar': 'الإدارة المالية',
    'name_en': 'Finance',
    'name_fr': 'Finances',
    'version': 1,
    'depth': 0,
    'parent_id': null,
    'parent_code': null,
    'branch_id': null,
    'branch_code': null,
    'archived': false,
  };
  Widget app(HostClient client) => ProviderScope(
    overrides: [
      sessionProvider.overrideWith(_SignedIn.new),
      hostProvider.overrideWithValue(client),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: const OrganizationDirectory(company: company),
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
    'manager creates nested section and archives it with a refreshed tree',
    (tester) async {
      final rows = <Map<String, dynamic>>[
        {...root},
      ];
      Map<String, dynamic>? savedRequest;
      final httpClient = MockClient((request) async {
        expect(
          request.headers['authorization'],
          'Bearer organization-test-session',
        );
        if (request.method == 'GET') {
          return _json({
            'organization_units': rows,
            'branches': [],
            'can_manage': true,
          }, 200);
        }
        if (request.method == 'POST') {
          savedRequest = jsonDecode(request.body) as Map<String, dynamic>;
          final row = {
            ...savedRequest!,
            'id': 'section-id',
            'version': 1,
            'depth': 1,
            'parent_code': 'FIN',
            'branch_code': null,
            'archived': false,
          };
          rows.add(row);
          return _json({'organization_unit': row}, 201);
        }
        if (request.method == 'DELETE') {
          rows.removeWhere((row) => row['id'] == 'section-id');
          return _json({
            'organization_unit': {'id': 'section-id', 'archived': true},
          }, 200);
        }
        throw StateError('Unexpected request');
      });
      await open(tester, httpClient);
      expect(find.textContaining('Finance'), findsOneWidget);
      await tester.tap(find.text('Add unit'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('organization-kind')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Section').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('organization-parent-section-')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finance · FIN').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('organization-code')),
        'PAY',
      );
      await tester.enterText(
        find.byKey(const ValueKey('organization-name-ar')),
        'الرواتب',
      );
      await tester.enterText(
        find.byKey(const ValueKey('organization-name-en')),
        'Payroll',
      );
      await tester.enterText(
        find.byKey(const ValueKey('organization-name-fr')),
        'Paie',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(savedRequest?['parent_id'], 'department-id');
      expect(savedRequest?['branch_id'], isNull);
      expect(find.textContaining('Payroll'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive unit'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Archive unit'));
      await tester.pumpAndSettle();
      expect(find.text('No organization units have been added.'), findsNothing);
      expect(rows.map((row) => row['id']), ['department-id']);
    },
  );

  testWidgets('read-only account sees the hierarchy without write controls', (
    tester,
  ) async {
    final httpClient = MockClient(
      (request) async => _json({
        'organization_units': [root],
        'branches': [],
        'can_manage': false,
      }, 200),
    );
    await open(tester, httpClient);
    expect(find.text('Finance · Department'), findsOneWidget);
    expect(find.text('Add unit'), findsNothing);
    expect(find.byType(PopupMenuButton<String>), findsNothing);
  });
}
