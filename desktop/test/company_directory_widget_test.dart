import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends SessionController {
  @override
  String? build() => 'company-widget-session';
}

http.Response _response(Map<String, dynamic> data, int status) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(data)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Future<void> _open(WidgetTester tester, MockClient client) async {
  addTearDown(client.close);
  await tester.binding.setSurfaceSize(const Size(1024, 768));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appearanceProvider.overrideWith(
          () => SavedAppearance((
            locale: const Locale('en'),
            theme: ThemeMode.light,
          )),
        ),
        sessionProvider.overrideWith(_SignedIn.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://server200:8788'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: const HrProApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'company creator saves multilingual profile, edits and archives from Windows directory',
    (tester) async {
      Map<String, dynamic>? row;
      final operations = <String>{};
      final client = MockClient((req) async {
        expect(req.headers['authorization'], 'Bearer company-widget-session');
        if (req.method == 'GET') {
          return _response({
            'companies': [?row],
            'can_create': true,
          }, 200);
        }
        expect(operations.add(req.headers['x-operation-id']!), true);
        if (req.method == 'DELETE') {
          expect(req.headers['if-match'], '2');
          row = null;
          return _response({'company': {}}, 200);
        }
        final fields = jsonDecode(req.body) as Map<String, dynamic>;
        if (req.method == 'PUT') {
          expect(req.headers['if-match'], '1');
        }
        row = {
          ...fields,
          'id': 'synthetic-company',
          'version': req.method == 'POST' ? 1 : 2,
          'can_manage': true,
        };
        return _response({'company': row}, req.method == 'POST' ? 201 : 200);
      });
      await _open(tester, client);
      await tester.tap(find.text('Create company'));
      await tester.pumpAndSettle();
      Future<void> put(String key, String value) async {
        final field = find.byKey(ValueKey('company-field-$key'));
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
      }

      await put('code', 'local');
      await put('name_ar', 'شركة محلية');
      await put('name_en', 'Local company');
      await put('name_fr', 'Société locale');
      await put('tax_number', '0012');
      await put('registration_number', 'B-13');
      await put('nssf_number', '0014');
      await put('address', 'Beirut');
      await put('phone', '01010000');
      await put('currency', 'usd');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(row?['name_ar'], 'شركة محلية');
      expect(row?['name_fr'], 'Société locale');
      expect(row?['currency'], 'USD');
      expect(find.text('Local company'), findsOneWidget);
      Future<void> menu(String choice) async {
        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(choice));
        await tester.pumpAndSettle();
      }

      await menu('Edit company');
      await put('name_en', 'Edited company');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Edited company'), findsOneWidget);
      expect(row?['nssf_number'], '0014');
      await menu('Archive company');
      await tester.tap(find.widgetWithText(FilledButton, 'Archive company'));
      await tester.pumpAndSettle();
      expect(
        find.text('Your account has no available companies.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('reader sees company details without mutation controls', (
    tester,
  ) async {
    final client = MockClient((req) async {
      expect(req.method, 'GET');
      return _response({
        'can_create': false,
        'companies': [
          {
            'id': '1',
            'code': 'CO',
            'name_en': 'Reader company',
            'name_ar': 'شركة',
            'name_fr': 'Société',
            'tax_number': '000123',
            'can_manage': false,
          },
        ],
      }, 200);
    });
    await _open(tester, client);
    expect(find.text('Create company'), findsNothing);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Edit company'), findsNothing);
    expect(find.text('Archive company'), findsNothing);
    await tester.tap(find.text('Company profile'));
    await tester.pumpAndSettle();
    expect(find.text('000123'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    expect(
      tester
          .widgetList<TextField>(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            ),
          )
          .every((field) => field.readOnly),
      true,
    );
  });
}
