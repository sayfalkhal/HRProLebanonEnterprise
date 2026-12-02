import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/branch_directory.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _TestSession extends SessionController {
  @override
  String? build() => 'synthetic-session';
}

http.Response jsonResponse(Object data, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const company = Company('a', 'EX', {'en': 'Test company'});
  Widget app(HostClient client) => ProviderScope(
    overrides: [
      sessionProvider.overrideWith(_TestSession.new),
      hostProvider.overrideWithValue(client),
    ],
    child: const MaterialApp(
      locale: Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: BranchDirectory(company),
    ),
  );

  testWidgets('manager adds a branch and sees it in the refreshed directory', (
    tester,
  ) async {
    final items = <Map<String, dynamic>>[];
    final httpClient = MockClient((req) async {
      expect(req.headers['authorization'], 'Bearer synthetic-session');
      if (req.method == 'POST') {
        expect(
          req.headers['x-operation-id'],
          matches(RegExp(r'^[0-9a-f-]{36}$')),
        );
        final fields = jsonDecode(req.body) as Map<String, dynamic>;
        items.add({...fields, 'id': 'row-a', 'version': 1, 'archived': false});
        return jsonResponse({'branch': items.single}, 201);
      }
      return jsonResponse({'branches': items, 'can_manage': true}, 200);
    });
    addTearDown(httpClient.close);
    await tester.pumpWidget(
      app(
        HostClient(
          Uri.parse('https://server200:8788'),
          httpClient,
          allowLoopbackHttp: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('This company has no branches.'), findsOneWidget);
    await tester.tap(find.text('Add branch'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'NORTH');
    await tester.enterText(fields.at(1), 'فرع الشمال');
    await tester.enterText(fields.at(2), 'North branch');
    await tester.enterText(fields.at(3), 'Succursale Nord');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('North branch'), findsOneWidget);
    expect(find.text('NORTH'), findsOneWidget);
  });

  testWidgets('view-only account does not get branch write controls', (
    tester,
  ) async {
    final httpClient = MockClient(
      (_) async => jsonResponse({
        'branches': [
          {
            'id': 'row-a',
            'code': 'NO',
            'name_ar': 'فرع',
            'name_en': 'North',
            'name_fr': 'Nord',
            'version': 1,
            'archived': false,
          },
        ],
        'can_manage': false,
      }, 200),
    );
    addTearDown(httpClient.close);
    await tester.pumpWidget(
      app(
        HostClient(
          Uri.parse('https://server200:8788'),
          httpClient,
          allowLoopbackHttp: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('North'), findsOneWidget);
    expect(find.text('Add branch'), findsNothing);
    expect(find.byType(PopupMenuButton<bool>), findsNothing);
  });
}
