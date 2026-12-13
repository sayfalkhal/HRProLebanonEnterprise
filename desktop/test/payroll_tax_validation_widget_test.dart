import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/payroll_periods_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _PayrollTaxValidationSession extends SessionController {
  @override
  String? build() => 'payroll-tax-validation-test-session';
}

const _company = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
}, canManage: true);

const _taxPolicyPath =
    '/v1/companies/company-id/payroll/income-tax-policies';

class _TaxPolicyHarness {
  _TaxPolicyHarness() {
    client = MockClient((request) async {
      if (request.method == 'GET') {
        if (request.url.path ==
            '/v1/companies/company-id/payroll/periods') {
          return _json({'periods': []});
        }
        if (request.url.path ==
            '/v1/companies/company-id/payroll/income-tax-fx-rates') {
          return _json({'rates': []});
        }
        if (request.url.path.startsWith('/v1/companies/company-id/payroll/')) {
          return _json({'policies': []});
        }
      }
      if (request.method == 'POST' && request.url.path == _taxPolicyPath) {
        postBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _json({'policy': jsonDecode(request.body)}, status: 201);
      }
      fail('Unexpected payroll request: ${request.method} ${request.url}');
    });
  }

  late final MockClient client;
  final postBodies = <Map<String, dynamic>>[];

  http.Response _json(Object body, {int status = 200}) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Widget app(Locale locale) => ProviderScope(
    overrides: [
      sessionProvider.overrideWith(_PayrollTaxValidationSession.new),
      hostProvider.overrideWithValue(
        HostClient(
          Uri.parse('https://server200:8788'),
          client,
          allowLoopbackHttp: false,
        ),
      ),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const PayrollPeriodsPage(company: _company),
    ),
  );
}

Future<void> _selectDate(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(TextButton).last);
  await tester.pumpAndSettle();
}

Future<void> _fillTaxPolicy(
  WidgetTester tester, {
  required String brackets,
}) async {
  await tester.enterText(
    find.byKey(const ValueKey('tax-policy-brackets')),
    brackets,
  );
  await tester.enterText(
    find.byKey(const ValueKey('tax-policy-codes')),
    'regular_salary',
  );
  await tester.enterText(
    find.byKey(const ValueKey('tax-policy-personal')),
    '0',
  );
  await tester.enterText(
    find.byKey(const ValueKey('tax-policy-spouse')),
    '0',
  );
  await tester.enterText(
    find.byKey(const ValueKey('tax-policy-child')),
    '0',
  );
  await tester.enterText(
    find.byKey(const ValueKey('tax-policy-daily')),
    '0',
  );
  await tester.enterText(
    find.byKey(const ValueKey('tax-policy-reference')),
    'Synthetic tax statute',
  );
  await tester.enterText(
    find.byKey(const ValueKey('tax-policy-source')),
    'https://example.org/tax-law',
  );
  await _selectDate(tester, 'tax-policy-effective-date');
  await _selectDate(tester, 'tax-policy-review-date');
}

void main() {
  testWidgets('rejects nonpositive, duplicate and descending tax limits before POST', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 2800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (final brackets in [
      '0:2\n*:20',
      '6000000:2\n6000000:4\n*:20',
      '15000000:2\n6000000:4\n*:20',
    ]) {
      final harness = _TaxPolicyHarness();
      addTearDown(harness.client.close);
      await tester.pumpWidget(harness.app(const Locale('en')));
      await tester.pumpAndSettle();
      await _fillTaxPolicy(tester, brackets: brackets);
      await tester.tap(find.byKey(const ValueKey('tax-policy-save')));
      await tester.pumpAndSettle();

      expect(harness.postBodies, isEmpty, reason: 'Rejected: $brackets');
      expect(
        find.textContaining('strictly increasing'),
        findsOneWidget,
      );
    }
  });

  testWidgets('accepts ascending tax limits and submits the final * unchanged', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 2800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final harness = _TaxPolicyHarness();
    addTearDown(harness.client.close);
    await tester.pumpWidget(harness.app(const Locale('en')));
    await tester.pumpAndSettle();

    await _fillTaxPolicy(
      tester,
      brackets: '6000000:2\n15000000:4\n*:20',
    );
    await tester.tap(find.byKey(const ValueKey('tax-policy-save')));
    await tester.pumpAndSettle();

    expect(harness.postBodies, hasLength(1));
    expect(harness.postBodies.single['annual_brackets'], [
      {'annual_upper_bound_minor': 600000000, 'rate_basis_points': 200},
      {'annual_upper_bound_minor': 1500000000, 'rate_basis_points': 400},
      {'annual_upper_bound_minor': null, 'rate_basis_points': 2000},
    ]);
  });

  testWidgets('shows localized tax limit rejection in Arabic, English and French', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 2800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const cases = [
      (Locale('ar'), 'تحقق من شرائح الضريبة: يجب أن تكون الحدود السنوية موجبة ومتزايدة بالترتيب، مع استخدام * للحد الأخير فقط.'),
      (Locale('en'), 'Check the tax bands: annual limits must be positive and strictly increasing, with * used only for the final limit.'),
      (Locale('fr'), 'Vérifiez les tranches : les limites annuelles doivent être positives et strictement croissantes, avec * uniquement pour la dernière limite.'),
    ];
    for (final (locale, messageFragment) in cases) {
      final harness = _TaxPolicyHarness();
      addTearDown(harness.client.close);
      await tester.pumpWidget(harness.app(locale));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tax-policy-brackets')),
        '6000000:2\n6000000:4\n*:20',
      );
      await tester.tap(find.byKey(const ValueKey('tax-policy-save')));
      await tester.pumpAndSettle();

      expect(harness.postBodies, isEmpty);
      expect(find.textContaining(messageFragment), findsOneWidget);
    }
  });
}
