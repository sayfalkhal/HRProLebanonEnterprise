import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/staffing_plan_client.dart';
import 'package:hrpro_desktop/presentation/staffing_plan_page.dart';

class _SignedInSession extends SessionController {
  @override
  String? build() => 'synthetic-test-token';
}

class _StaffingPlanClientFake implements StaffingPlanClient {
  _StaffingPlanClientFake({
    this.plans = const [],
    this.canCreate = false,
    this.listError,
    this.initialDetail,
    this.refreshedDetail,
  });

  final List<StaffingPlan> plans;
  final bool canCreate;
  final Object? listError;
  final StaffingPlan? initialDetail;
  final StaffingPlan? refreshedDetail;
  int detailCalls = 0;
  int updateCalls = 0;
  int createCalls = 0;

  @override
  Future<StaffingPlanListResult> listPlans({
    required String token,
    required String companyId,
    String? periodStart,
    String? periodEnd,
    String? status,
    int limit = 100,
    int offset = 0,
  }) async {
    if (listError != null) throw listError!;
    return StaffingPlanListResult(
      plans: plans,
      canCreate: canCreate,
      limit: limit,
      offset: offset,
    );
  }

  @override
  Future<StaffingPlanDetailResult> getPlan({
    required String token,
    required String companyId,
    required String planId,
  }) async {
    detailCalls++;
    final plan = detailCalls > 1
        ? (refreshedDetail ?? initialDetail)
        : initialDetail;
    if (plan == null) throw StateError('Missing synthetic detail fixture');
    return StaffingPlanDetailResult(plan: plan);
  }

  @override
  Future<StaffingPlanDetailResult> createPlan({
    required String token,
    required String companyId,
    required String operationId,
    required String periodStart,
    required String periodEnd,
  }) async {
    createCalls++;
    return StaffingPlanDetailResult(
      plan: initialDetail ?? plans.first,
    );
  }

  @override
  Future<StaffingPlanDetailResult> updatePlan({
    required String token,
    required String companyId,
    required String planId,
    required int expectedVersion,
    required String operationId,
    required String periodStart,
    required String periodEnd,
  }) async {
    updateCalls++;
    throw const HostError(ApiFailure.conflict);
  }

  @override
  Future<StaffingPlanDetailResult> createLine({
    required String token,
    required String companyId,
    required String planId,
    required int expectedPlanVersion,
    required String operationId,
    required StaffingPlanLineInput input,
  }) async => StaffingPlanDetailResult(
    plan: initialDetail ?? plans.first,
  );

  @override
  Future<StaffingPlanDetailResult> updateLine({
    required String token,
    required String companyId,
    required String planId,
    required String lineId,
    required int expectedPlanVersion,
    required String operationId,
    required StaffingPlanLineInput input,
  }) async => StaffingPlanDetailResult(
    plan: initialDetail ?? plans.first,
  );

  @override
  Future<StaffingPlanDetailResult> archivePlan({
    required String token,
    required String companyId,
    required String planId,
    required int expectedVersion,
    required String operationId,
  }) async => StaffingPlanDetailResult(
    plan: initialDetail ?? plans.first,
  );
}

StaffingPlan _plan({
  String start = '2032-01-01',
  String end = '2032-12-31',
  int version = 4,
  bool canEdit = false,
  bool canArchive = false,
  bool canCreateLine = false,
  List<StaffingPlanBudgetTotal> budgets = const [
    StaffingPlanBudgetTotal(currency: 'USD', amount: '125.50'),
    StaffingPlanBudgetTotal(currency: 'LBP', amount: '2500000'),
  ],
}) => StaffingPlan(
  id: 'plan-synthetic-1',
  companyId: 'company-synthetic-1',
  periodStart: start,
  periodEnd: end,
  status: 'draft',
  version: version,
  createdAt: '2031-12-01T00:00:00Z',
  updatedAt: '2031-12-02T00:00:00Z',
  lineCount: 2,
  plannedHeadcount: 3,
  budgetsByCurrency: budgets,
  canEditPlan: canEdit,
  canArchive: canArchive,
  canCreateLine: canCreateLine,
);

Widget _app(
  _StaffingPlanClientFake client, {
  String languageCode = 'en',
}) => ProviderScope(
  overrides: [sessionProvider.overrideWith(_SignedInSession.new)],
  child: MaterialApp(
    locale: Locale(languageCode),
    supportedLocales: const [Locale('ar'), Locale('en'), Locale('fr')],
    home: StaffingPlanPage(
      company: const Company('company-synthetic-1', 'SYN', {
        'ar': 'شركة اختبارية',
        'en': 'Synthetic company',
        'fr': 'Société fictive',
      }),
      client: client,
    ),
  ),
);

void main() {
  testWidgets('capabilities hide create, header edit, and archive controls', (
    tester,
  ) async {
    final plan = _plan();
    final client = _StaffingPlanClientFake(
      plans: [plan],
      initialDetail: plan,
      canCreate: false,
    );

    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2032-01-01 – 2032-12-31').first);
    await tester.pumpAndSettle();

    expect(find.text('New plan'), findsNothing);
    expect(find.text('Edit period'), findsNothing);
    expect(find.text('Archive'), findsNothing);
    expect(find.textContaining('employee-synthetic'), findsNothing);
    expect(find.textContaining('candidate-synthetic'), findsNothing);
  });

  testWidgets('line create capability is independent from header edit', (
    tester,
  ) async {
    final plan = _plan(canEdit: false, canCreateLine: true);
    await tester.pumpWidget(
      _app(
        _StaffingPlanClientFake(
          plans: [plan],
          initialDetail: plan,
          canCreate: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('2032-01-01 – 2032-12-31').first);
    await tester.pumpAndSettle();

    expect(find.text('Add line'), findsOneWidget);
    expect(find.text('Edit period'), findsNothing);
    expect(find.text('Archive'), findsNothing);
  });

  for (final locale in [
    (
      language: 'en',
      heading: 'Staffing plans',
      direction: TextDirection.ltr,
    ),
    (
      language: 'ar',
      heading: 'خطط التوظيف',
      direction: TextDirection.rtl,
    ),
    (
      language: 'fr',
      heading: 'Plans de recrutement',
      direction: TextDirection.ltr,
    ),
  ]) {
    testWidgets(
      'uses ' + locale.language + ' locale direction and labels',
      (tester) async {
        final plan = _plan();
        await tester.pumpWidget(
          _app(
            _StaffingPlanClientFake(plans: [plan]),
            languageCode: locale.language,
          ),
        );
        await tester.pumpAndSettle();

        final heading = find.text(locale.heading);
        expect(heading, findsOneWidget);
        expect(
          Directionality.of(tester.element(heading)),
          locale.direction,
        );
        expect(find.textContaining('employee-synthetic'), findsNothing);
        expect(find.textContaining('candidate-synthetic'), findsNothing);
      },
    );
  }

  testWidgets('keeps USD and LBP subtotals separate', (tester) async {
    final plan = _plan();
    await tester.pumpWidget(
      _app(_StaffingPlanClientFake(plans: [plan])),
    );
    await tester.pumpAndSettle();

    expect(find.text('125.50 USD'), findsOneWidget);
    expect(find.text('2500000 LBP'), findsOneWidget);
    expect(find.text('2500125.50'), findsNothing);
  });

  testWidgets('shows an empty state when no plans are available', (
    tester,
  ) async {
    await tester.pumpWidget(_app(_StaffingPlanClientFake()));
    await tester.pumpAndSettle();

    expect(find.text('No plans match these filters.'), findsOneWidget);
  });

  testWidgets('localizes a forbidden list response', (tester) async {
    await tester.pumpWidget(
      _app(
        _StaffingPlanClientFake(
          listError: const HostError(ApiFailure.forbidden),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('You do not have access to staffing plans.'),
      findsOneWidget,
    );
  });

  testWidgets('rejects a period whose end is earlier than its start', (
    tester,
  ) async {
    final client = _StaffingPlanClientFake(canCreate: true);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    await tester.tap(find.text('New plan'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      '2032-12-31',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      '2032-01-01',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(client.createCalls, 0);
  });

  testWidgets('refreshes plan detail after a stale-version conflict', (
    tester,
  ) async {
    final plan = _plan(canEdit: true);
    final refreshed = _plan(
      start: '2031-02-01',
      version: 5,
      canEdit: true,
    );
    final client = _StaffingPlanClientFake(
      plans: [plan],
      initialDetail: plan,
      refreshedDetail: refreshed,
    );

    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2032-01-01 – 2032-12-31').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit period'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), '2031-02-01');
    await tester.enterText(find.byType(TextFormField).at(1), '2031-12-31');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(client.updateCalls, 1);
    expect(client.detailCalls, 2);
    expect(find.text('2031-02-01 – 2032-12-31'), findsOneWidget);
  });
}
