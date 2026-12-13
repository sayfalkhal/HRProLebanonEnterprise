import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/expense_claim_workflow.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only localization regression coverage. NOT RUN under the owner gate.

class _CategoryLabelSession extends SessionController {
  @override
  String? build() => 'expense-category-label-session';
}

const _companyId = '94000000-0000-4000-a000-000000000001';
const _company = Company(_companyId, 'F42', {
  'ar': 'شركة المصاريف',
  'en': 'Expense company',
  'fr': 'Entreprise de frais',
});

http.Response _json(Object value) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<void> _expectCodeLabel(
  WidgetTester tester, {
  required Locale locale,
  required String expected,
}) async {
  final client = MockClient((request) async {
    if (request.method == 'GET' &&
        request.url.path.endsWith('/expense-claim-categories')) {
      return _json({'categories': [], 'capabilities': {'can_configure': true}});
    }
    if (request.method == 'GET' &&
        request.url.path.endsWith('/expense-claim-currencies')) {
      return _json({'currencies': [], 'capabilities': {'can_configure': true}});
    }
    if (request.method == 'GET' &&
        request.url.path.endsWith('/expense-claim-review-policies')) {
      return _json({'policy': null, 'capabilities': {'can_configure': true}});
    }
    return _json({'category': {'id': 'category-1', 'active': true, 'version': 1}});
  });
  addTearDown(client.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_CategoryLabelSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://expense-category-label.test'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const ExpenseClaimConfigurationPage(company: _company),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('expense-category-create')));
  await tester.pumpAndSettle();
  expect(find.text(expected), findsOneWidget);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('category code label is localized in Arabic, English, and French',
      (tester) async {
    await _expectCodeLabel(
      tester,
      locale: const Locale('ar'),
      expected: 'الرمز',
    );
    await _expectCodeLabel(
      tester,
      locale: const Locale('en'),
      expected: 'Code',
    );
    await _expectCodeLabel(
      tester,
      locale: const Locale('fr'),
      expected: 'Code',
    );
  });
}
