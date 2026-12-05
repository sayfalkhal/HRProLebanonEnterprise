import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/expense_claim_limit_client.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/expense_claim_limits_page.dart';

final class _LimitSession extends SessionController {
  @override
  String? build() => 'limit-session';
}

const _company = Company(
  'company-a',
  'A',
  {'ar': 'شركة أ', 'en': 'Company A', 'fr': 'Société A'},
);

const _category = ExpenseClaimLimitCategory(
  id: 'category-a',
  code: 'TRAVEL',
  labelAr: 'سفر',
  labelEn: 'Travel',
  labelFr: 'Voyage',
);

ExpenseClaimLimitRecord _limit({String? branchId}) => ExpenseClaimLimitRecord(
  id: 'limit-a',
  branchId: branchId,
  categoryId: _category.id,
  currency: 'USD',
  jobTitleId: null,
  effectiveFrom: '2026-01-01',
  effectiveTo: null,
  kind: 'maximum',
  maximumAmount: '250.00',
  active: true,
  version: 3,
);

class _FakeExpenseClaimLimitClient implements ExpenseClaimLimitClient {
  _FakeExpenseClaimLimitClient({this.canConfigure = true, this.branchId});

  final bool canConfigure;
  final String? branchId;
  final limits = <ExpenseClaimLimitRecord>[];
  final loadScopes = <String?>[];
  final fieldsCreated = <Map<String, Object?>>[];
  final createScopes = <String?>[];
  final createOperations = <String>[];
  final fieldsUpdated = <Map<String, Object?>>[];
  final updateRows = <ExpenseClaimLimitRecord>[];
  final updateOperations = <String>[];

  @override
  Future<ExpenseClaimLimitSnapshot> load(
    String token,
    String companyId, {
    String? branchId,
  }) async {
    loadScopes.add(branchId);
    return ExpenseClaimLimitSnapshot(
      limits: limits,
      categories: const [_category],
      currencies: const ['USD'],
      canConfigure: canConfigure,
    );
  }

  @override
  Future<void> create(
    String token,
    String companyId, {
    required String? branchId,
    required Map<String, Object?> fields,
    required String operationId,
  }) async {
    createScopes.add(branchId);
    fieldsCreated.add(fields);
    createOperations.add(operationId);
  }

  @override
  Future<void> update(
    String token,
    String companyId,
    ExpenseClaimLimitRecord limit, {
    required Map<String, Object?> fields,
    required String operationId,
  }) async {
    updateRows.add(limit);
    fieldsUpdated.add(fields);
    updateOperations.add(operationId);
  }
}

Widget _app(Widget home) => ProviderScope(
  overrides: [sessionProvider.overrideWith(_LimitSession.new)],
  child: MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: home,
  ),
);

void main() {
  testWidgets('creates explicit decimal rule in one exact branch scope', (
    tester,
  ) async {
    final client = _FakeExpenseClaimLimitClient(branchId: 'branch-a');
    await tester.pumpWidget(
      _app(
        ExpenseClaimLimitsPage(
          company: _company,
          branchId: 'branch-a',
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('One exact branch only'), findsOneWidget);
    expect(client.loadScopes, ['branch-a']);
    expect(find.byKey(const ValueKey('expense-claim-limit-create')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('expense-claim-limit-create')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('expense-limit-effective-from')),
      '2026-01-01',
    );
    await tester.enterText(
      find.byKey(const ValueKey('expense-limit-maximum-amount')),
      '1250.005',
    );
    await tester.tap(find.byKey(const ValueKey('expense-limit-save')));
    await tester.pumpAndSettle();

    expect(client.createScopes, ['branch-a']);
    expect(client.fieldsCreated.single, {
      'category_id': 'category-a',
      'currency': 'USD',
      'job_title_id': null,
      'effective_from': '2026-01-01',
      'effective_to': null,
      'limit_kind': 'maximum',
      'maximum_amount': '1250.005',
      'active': true,
    });
    expect(client.createOperations.single, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });

  testWidgets('updates only mutable fields and preserves target identity', (
    tester,
  ) async {
    final client = _FakeExpenseClaimLimitClient()
      ..limits.add(_limit());
    await tester.pumpWidget(
      _app(
        ExpenseClaimLimitsPage(
          company: _company,
          branchId: null,
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-claim-limit-edit-limit-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-limit-edit-kind')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explicitly unlimited').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-limit-edit-save')));
    await tester.pumpAndSettle();

    expect(client.updateRows.single.version, 3);
    expect(client.fieldsUpdated.single.keys.toSet(), {
      'effective_from',
      'effective_to',
      'limit_kind',
      'maximum_amount',
      'active',
    });
    expect(client.fieldsUpdated.single['limit_kind'], 'unlimited');
    expect(client.fieldsUpdated.single['maximum_amount'], isNull);
  });

  testWidgets('rejects noncanonical and overlong decimal amounts before submit', (
    tester,
  ) async {
    final client = _FakeExpenseClaimLimitClient();
    await tester.pumpWidget(
      _app(
        ExpenseClaimLimitsPage(
          company: _company,
          branchId: null,
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-claim-limit-create')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('expense-limit-effective-from')),
      '2026-01-01',
    );

    for (final invalidAmount in ['01', '1' + List.filled(100, '0').join()]) {
      await tester.enterText(
        find.byKey(const ValueKey('expense-limit-maximum-amount')),
        invalidAmount,
      );
      await tester.tap(find.byKey(const ValueKey('expense-limit-save')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a plain decimal amount.'), findsOneWidget);
      expect(client.createScopes, isEmpty);
    }
    await tester.enterText(
      find.byKey(const ValueKey('expense-limit-maximum-amount')),
      '0',
    );
    await tester.tap(find.byKey(const ValueKey('expense-limit-save')));
    await tester.pumpAndSettle();
    expect(client.createScopes, [null]);
    expect(client.fieldsCreated.single['maximum_amount'], '0');
  });

  testWidgets('hides configuration when server denies exact-scope capability', (
    tester,
  ) async {
    final client = _FakeExpenseClaimLimitClient(canConfigure: false);
    await tester.pumpWidget(
      _app(
        ExpenseClaimLimitsPage(
          company: _company,
          branchId: null,
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('expense-claim-limit-create')), findsNothing);
    expect(find.text('You cannot configure limits in this exact scope.'), findsOneWidget);
  });
}
