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

// Source-only read-error recovery coverage. NOT RUN under the owner gate.

final class _EosReadRetrySession extends SessionController {
  @override
  String? build() => 'eos-read-retry-session';
}

const _company = Company('company-a', 'A', {
  'ar': 'شركة أ',
  'en': 'Company A',
  'fr': 'Société A',
}, canReadSensitive: true);

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _source() => {
  'id': 'd0662fd5-846e-4542-93a7-93410b1bddc6',
  'source_version': 2,
  'source_title': 'Synthetic source reference',
  'jurisdiction_reference': 'Synthetic jurisdiction',
  'source_reference': 'Synthetic public citation',
  'source_published_on': null,
  'effective_from': '2020-02-03',
  'effective_to': null,
  'content_sha256': null,
  'verification_status': 'unverified',
  'created_by': '68a09152-5582-451f-9d7c-39b1efbbd94a',
  'created_at': '2026-12-06T09:30:00Z',
};

Future<void> _expectReadRetryRecovery(
  WidgetTester tester, {
  required String locale,
  required String errorLabel,
  required String retryLabel,
  required String statusLabel,
}) async {
  var reads = 0;
  final client = MockClient((request) async {
    expect(request.method, 'GET');
    expect(request.url.path, '/v1/companies/company-a/eos/policy-sources');
    reads++;
    if (reads == 1) return _json({'error': 'synthetic_source_unavailable'}, 503);
    return _json({'sources': [_source()]});
  });
  addTearDown(client.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_EosReadRetrySession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://eos-read-retry.test'),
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

  expect(reads, 1);
  expect(find.text(errorLabel), findsOneWidget);
  expect(find.text(retryLabel), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('eos-policy-sources-retry')));
  await tester.pumpAndSettle();

  expect(reads, 2);
  expect(find.text(errorLabel), findsNothing);
  expect(find.textContaining('Synthetic source reference · v2'), findsOneWidget);
  expect(find.text(statusLabel), findsOneWidget);
  expect(find.text('synthetic_source_unavailable'), findsNothing);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('source list read failure can recover in Arabic', (tester) async {
    await _expectReadRetryRecovery(
      tester,
      locale: 'ar',
      errorLabel: 'تعذر تحميل سجل المصادر أو تسجيل المرجع.',
      retryLabel: 'إعادة المحاولة',
      statusLabel: 'غير متحقق منه',
    );
  });

  testWidgets('source list read failure can recover in English', (tester) async {
    await _expectReadRetryRecovery(
      tester,
      locale: 'en',
      errorLabel: 'Could not load the source register or record the reference.',
      retryLabel: 'Retry',
      statusLabel: 'Unverified',
    );
  });

  testWidgets('source list read failure can recover in French', (tester) async {
    await _expectReadRetryRecovery(
      tester,
      locale: 'fr',
      errorLabel: 'Impossible de charger le registre ou d’enregistrer la référence.',
      retryLabel: 'Réessayer',
      statusLabel: 'Non vérifié',
    );
  });
}
