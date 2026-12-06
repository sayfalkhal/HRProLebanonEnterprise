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

// Source-only validation regression coverage. NOT RUN under the owner gate.

final class _EosDateOrderSession extends SessionController {
  @override
  String? build() => 'eos-date-order-session';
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

Future<void> _expectReversedDateBlocked(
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
        sessionProvider.overrideWith(_EosDateOrderSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://eos-date-order.test'),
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
  await enter('eos-source-effective-to', '2020-02-02');
  final append = find.byKey(const ValueKey('eos-policy-source-append'));
  await tester.ensureVisible(append);
  await tester.tap(append);
  await tester.pumpAndSettle();

  expect(methods, ['GET']);
  expect(find.text(expectedMessage), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _expectInvalidCalendarDateBlocked(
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
        sessionProvider.overrideWith(_EosDateOrderSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://eos-date-order.test'),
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
  await enter('eos-source-effective-from', '2020-02-30');
  final append = find.byKey(const ValueKey('eos-policy-source-append'));
  await tester.ensureVisible(append);
  await tester.tap(append);
  await tester.pumpAndSettle();

  expect(methods, ['GET']);
  expect(find.text(expectedMessage), findsOneWidget);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('reversed effective dates are blocked in Arabic', (tester) async {
    await _expectReversedDateBlocked(
      tester,
      locale: 'ar',
      expectedMessage: 'يجب ألا يسبق تاريخ الانتهاء تاريخ البداية.',
    );
  });

  testWidgets('reversed effective dates are blocked in English', (tester) async {
    await _expectReversedDateBlocked(
      tester,
      locale: 'en',
      expectedMessage: 'The end date cannot be before the start date.',
    );
  });

  testWidgets('reversed effective dates are blocked in French', (tester) async {
    await _expectReversedDateBlocked(
      tester,
      locale: 'fr',
      expectedMessage: 'La date de fin ne peut pas précéder la date de début.',
    );
  });

  testWidgets('impossible calendar date is blocked in Arabic', (tester) async {
    await _expectInvalidCalendarDateBlocked(
      tester,
      locale: 'ar',
      expectedMessage: 'التاريخ غير صالح.',
    );
  });

  testWidgets('impossible calendar date is blocked in English', (tester) async {
    await _expectInvalidCalendarDateBlocked(
      tester,
      locale: 'en',
      expectedMessage: 'The date is invalid.',
    );
  });

  testWidgets('impossible calendar date is blocked in French', (tester) async {
    await _expectInvalidCalendarDateBlocked(
      tester,
      locale: 'fr',
      expectedMessage: 'La date n’est pas valide.',
    );
  });
}
