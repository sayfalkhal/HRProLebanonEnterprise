import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/expense_claim_limit_client.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/expense_claim_limits_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _LimitSession extends SessionController {
  @override
  String? build() => 'limit-session';
}

const _company = Company(
  'company-a',
  'A',
  {'ar': 'شركة أ', 'en': 'Company A', 'fr': 'Société A'},
);

const _activeCategory = ExpenseClaimLimitCategory(
  id: 'category-active',
  code: 'TRAVEL',
  labelAr: 'سفر',
  labelEn: 'Travel',
  labelFr: 'Voyage',
  active: true,
);

const _inactiveCategory = ExpenseClaimLimitCategory(
  id: 'category-inactive',
  code: 'OLD',
  labelAr: 'قديم',
  labelEn: 'Old Travel',
  labelFr: 'Ancien',
  active: false,
);

ExpenseClaimLimitRecord _limit(String categoryId) => ExpenseClaimLimitRecord(
  id: 'limit-a',
  branchId: null,
  categoryId: categoryId,
  currency: 'USD',
  jobTitleId: null,
  effectiveFrom: '2026-01-01',
  effectiveTo: null,
  kind: 'maximum',
  maximumAmount: '250.00',
  active: true,
  version: 1,
);

class _FakeLimitClient implements ExpenseClaimLimitClient {
  _FakeLimitClient({
    this.categories = const [_activeCategory, _inactiveCategory],
    this.limits = const [],
  });

  final List<ExpenseClaimLimitCategory> categories;
  final List<ExpenseClaimLimitRecord> limits;

  @override
  Future<ExpenseClaimLimitSnapshot> load(
    String token,
    String companyId, {
    String? branchId,
  }) async => ExpenseClaimLimitSnapshot(
    limits: limits,
    categories: categories,
    currencies: const ['USD'],
    canConfigure: true,
  );

  @override
  Future<void> create(
    String token,
    String companyId, {
    required String? branchId,
    required Map<String, Object?> fields,
    required String operationId,
  }) async {}

  @override
  Future<void> update(
    String token,
    String companyId,
    ExpenseClaimLimitRecord limit, {
    required Map<String, Object?> fields,
    required String operationId,
  }) async {}
}

Widget _app(Widget home, {Locale locale = const Locale('en')}) => ProviderScope(
  overrides: [sessionProvider.overrideWith(_LimitSession.new)],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: home,
  ),
);

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test('HostExpenseClaimLimitClient preserves inactive category metadata', () async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/expense-claim-limits')) {
        return _json({'limits': [], 'capabilities': {'can_configure': true}});
      }
      if (request.url.path.endsWith('/expense-claim-categories')) {
        return _json({
          'categories': [
            {
              'id': _activeCategory.id,
              'code': _activeCategory.code,
              'label_ar': _activeCategory.labelAr,
              'label_en': _activeCategory.labelEn,
              'label_fr': _activeCategory.labelFr,
              'active': true,
            },
            {
              'id': _inactiveCategory.id,
              'code': _inactiveCategory.code,
              'label_ar': _inactiveCategory.labelAr,
              'label_en': _inactiveCategory.labelEn,
              'label_fr': _inactiveCategory.labelFr,
              'active': false,
            },
          ],
          'capabilities': {'can_configure': true},
        });
      }
      return _json({
        'currencies': [{'currency': 'USD', 'active': true}],
        'capabilities': {'can_configure': true},
      });
    });
    addTearDown(client.close);
    final host = HostClient(
      Uri.parse('https://host.example'),
      client,
      allowLoopbackHttp: false,
    );
    final loaded = await HostExpenseClaimLimitClient(host).load(
      'session-token',
      _company.id,
    );

    expect(loaded.categories, hasLength(2));
    expect(loaded.categories.map((row) => row.active), [true, false]);
    expect(loaded.categories.last.code, 'OLD');
    expect(loaded.categories.last.labelAr, 'قديم');
    expect(loaded.categories.last.labelEn, 'Old Travel');
    expect(loaded.categories.last.labelFr, 'Ancien');
  });

  testWidgets('create category choices include active rows only', (tester) async {
    await tester.pumpWidget(
      _app(ExpenseClaimLimitsPage(
        company: _company,
        branchId: null,
        client: _FakeLimitClient(),
      )),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-claim-limit-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-limit-category')));
    await tester.pumpAndSettle();

    expect(find.text('TRAVEL · Travel'), findsWidgets);
    expect(find.text('OLD · Old Travel'), findsNothing);
  });

  for (final locale in const [
    (Locale('en'), 'OLD · Old Travel · Inactive'),
    (Locale('ar'), 'OLD · قديم · غير نشطة'),
    (Locale('fr'), 'OLD · Ancien · Inactive'),
  ]) {
    testWidgets('existing inactive rule label is localized for ${locale.$1.languageCode}', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          ExpenseClaimLimitsPage(
            company: _company,
            branchId: null,
            client: _FakeLimitClient(
              limits: [_limit(_inactiveCategory.id)],
            ),
          ),
          locale: locale.$1,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining(locale.$2), findsOneWidget);
    });
  }

  for (final locale in const [
    (Locale('en'), 'Category unavailable in this scope'),
    (Locale('ar'), 'الفئة غير متاحة في هذا النطاق'),
    (Locale('fr'), 'Catégorie indisponible dans cette portée'),
  ]) {
    testWidgets('unknown rule category uses localized generic text for ${locale.$1.languageCode}', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          ExpenseClaimLimitsPage(
            company: _company,
            branchId: null,
            client: _FakeLimitClient(
              limits: [_limit('category-id-outside-this-scope')],
              categories: const [_activeCategory],
            ),
          ),
          locale: locale.$1,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining(locale.$2), findsOneWidget);
      expect(find.textContaining('category-id-outside-this-scope'), findsNothing);
    });
  }
}
