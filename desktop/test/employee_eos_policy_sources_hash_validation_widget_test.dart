import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_eos_policy_sources_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only request validation coverage. NOT RUN under the owner gate.

final class _EosHashSession extends SessionController {
  @override
  String? build() => 'eos-hash-session';
}

const _company = Company('company-a', 'A', {
  'ar': 'شركة أ',
  'en': 'Company A',
  'fr': 'Société A',
}, canReadSensitive: true, canManageEmployees: true);

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<void> _expectInvalidHashBlocked(
  WidgetTester tester, {
  required String locale,
  required String expectedMessage,
}) async {
  final methods = <String>[];
  final client = MockClient((request) async {
    methods.add(request.method);
    expect(request.url.path, '/v1/companies/company-a/eos/policy-sources');
    if (request.method == 'GET') return _json({'sources': []});
    return _json({'source': {}});
  });
  addTearDown(client.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_EosHashSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://eos-hash-validation.test'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const EmployeeEosPolicySourcesPage(company: _company),
      ),
    ),
  );
  await tester.pumpAndSettle();

  Future<void> enter(String key, String value) async {
    final field = find.byKey(ValueKey(key));
    await tester.ensureVisible(field);
    await tester.enterText(field, value);
  }

  await enter('eos-source-title', 'Synthetic source title');
  await enter('eos-source-jurisdiction', 'Synthetic jurisdiction');
  await enter('eos-source-reference', 'Synthetic public citation');
  await enter('eos-source-effective-from', '2020-02-03');
  await enter('eos-source-content-hash', List.filled(63, 'a').join());
  final append = find.byKey(const ValueKey('eos-policy-source-append'));
  await tester.ensureVisible(append);
  await tester.tap(append);
  await tester.pumpAndSettle();

  expect(methods, ['GET']);
  expect(find.text(expectedMessage), findsOneWidget);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('short SHA-256 digest is blocked in Arabic', (tester) async {
    await _expectInvalidHashBlocked(
      tester,
      locale: 'ar',
      expectedMessage: 'يجب أن يتكون SHA-256 من 64 خانة سداسية عشرية.',
    );
  });

  testWidgets('short SHA-256 digest is blocked in English', (tester) async {
    await _expectInvalidHashBlocked(
      tester,
      locale: 'en',
      expectedMessage: 'SHA-256 must contain 64 hexadecimal characters.',
    );
  });

  testWidgets('short SHA-256 digest is blocked in French', (tester) async {
    await _expectInvalidHashBlocked(
      tester,
      locale: 'fr',
      expectedMessage: 'SHA-256 doit contenir 64 caractères hexadécimaux.',
    );
  });
}
