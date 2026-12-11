import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

http.Response _jsonResponse(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Client _referenceHttpClient() => MockClient((request) async {
  if (request.url.path.endsWith('/organization-units')) {
    return _jsonResponse({
      'organization_units': [
        {
          'id': 'department-synthetic-1',
          'kind': 'department',
          'code': 'ENG',
          'name_ar': 'الهندسة',
          'name_en': 'Engineering',
          'name_fr': 'Ingénierie',
          'version': 1,
          'depth': 0,
          'archived': false,
        },
      ],
      'branches': <Object>[],
      'can_manage': false,
    });
  }
  if (request.url.path.endsWith('/job-titles')) {
    return _jsonResponse({'job_titles': <Object>[], 'can_manage': false});
  }
  return http.Response('{}', 404);
});

class _StaffingPlanClientFake implements StaffingPlanClient {
  _StaffingPlanClientFake({
    this.plans = const [],
    this.canCreate = false,
    this.listError,
    this.initialDetail,
    this.refreshedDetail,
    this.createPlanError,
    this.createPlanErrorAttempts = 0,
    this.createLineError,
    this.createLineErrorAttempts = 0,
  });

  final List<StaffingPlan> plans;
  final bool canCreate;
  final Object? listError;
  final StaffingPlan? initialDetail;
  final StaffingPlan? refreshedDetail;
  final Object? createPlanError;
  final int createPlanErrorAttempts;
  final Object? createLineError;
  final int createLineErrorAttempts;
  int detailCalls = 0;
  int updateCalls = 0;
  int createCalls = 0;
  final planOperationIds = <String>[];
  int createLineCalls = 0;
  StaffingPlanLineInput? lastLineInput;
  String? lastLineOperationId;
  final lineOperationIds = <String>[];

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
    planOperationIds.add(operationId);
    if (createPlanError != null && createCalls <= createPlanErrorAttempts) {
      throw createPlanError!;
    }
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
  }) async {
    createLineCalls++;
    lastLineInput = input;
    lastLineOperationId = operationId;
    lineOperationIds.add(operationId);
    if (createLineError != null && createLineCalls <= createLineErrorAttempts) {
      throw createLineError!;
    }
    return StaffingPlanDetailResult(
      plan: initialDetail ?? plans.first,
    );
  }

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
  overrides: [
    sessionProvider.overrideWith(_SignedInSession.new),
    hostProvider.overrideWith((ref) {
      final transport = _referenceHttpClient();
      ref.onDispose(transport.close);
      return HostClient(
        Uri.parse('https://server200:8788'),
        transport,
        allowLoopbackHttp: false,
      );
    }),
  ],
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

Future<void> _openAddLine(
  WidgetTester tester, {
  required String departmentName,
}) async {
  await tester.tap(find.text('2032-01-01 – 2032-12-31').first);
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.add));
  await tester.pumpAndSettle();
  await tester.tap(find.byType(DropdownButtonFormField<String>).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(departmentName).last);
  await tester.pumpAndSettle();
}

Future<void> _fillAndSaveLine(
  WidgetTester tester, {
  String headcount = '0',
  String amount = '0',
  String note = '',
}) async {
  await tester.enterText(find.byType(TextFormField).at(0), headcount);
  await tester.enterText(find.byType(TextFormField).at(1), amount);
  await tester.enterText(find.byType(TextFormField).at(2), note);
  await tester.tap(find.text('Save').last);
  await tester.pumpAndSettle();
}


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
    expect(
      find.textContaining('Additional planned seats: 3'),
      findsOneWidget,
    );
  });

  testWidgets('labels line inputs as additional planned seats', (tester) async {
    final plan = _plan(canCreateLine: true);
    final client = _StaffingPlanClientFake(
      plans: [plan],
      initialDetail: plan,
    );
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    await _openAddLine(tester, departmentName: 'Engineering');

    expect(find.text('Additional planned seats'), findsOneWidget);
    expect(find.text('Vacant employee count'), findsNothing);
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

  testWidgets('reuses an operation ID when plan creation is retried', (
    tester,
  ) async {
    final plan = _plan();
    final client = _StaffingPlanClientFake(
      plans: [plan],
      initialDetail: plan,
      canCreate: true,
      createPlanError: const HostError(ApiFailure.unavailable),
      createPlanErrorAttempts: 1,
    );
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    Future<void> createSamePlan() async {
      await tester.tap(find.text('New plan'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), '2032-01-01');
      await tester.enterText(find.byType(TextFormField).at(1), '2032-12-31');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    await createSamePlan();
    expect(client.createCalls, 1);
    expect(
      find.text('The plan could not be loaded or the change could not be saved.'),
      findsOneWidget,
    );

    await createSamePlan();

    expect(client.createCalls, 2);
    expect(client.planOperationIds, hasLength(2));
    expect(client.planOperationIds[0], client.planOperationIds[1]);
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

  testWidgets('refreshes line budget after a server conflict', (tester) async {
    final plan = _plan(canCreateLine: true);
    final refreshed = _plan(
      version: 5,
      budgets: const [
        StaffingPlanBudgetTotal(currency: 'USD', amount: '100.00'),
      ],
    );
    final client = _StaffingPlanClientFake(
      plans: [plan],
      initialDetail: plan,
      refreshedDetail: refreshed,
      createLineError: const HostError(ApiFailure.conflict),
      createLineErrorAttempts: 1,
    );
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await _openAddLine(tester, departmentName: 'Engineering');
    await _fillAndSaveLine(tester, amount: '1000.00');

    expect(client.createLineCalls, 1);
    expect(client.lastLineOperationId, isNotEmpty);
    expect(client.detailCalls, 2);
    expect(find.text('100.00 USD'), findsOneWidget);
    expect(
      find.text('The plan or its status changed. Refresh and retry.'),
      findsOneWidget,
    );
  });

  testWidgets('reuses an operation ID when a line save is retried', (
    tester,
  ) async {
    final plan = _plan(canCreateLine: true);
    final client = _StaffingPlanClientFake(
      plans: [plan],
      initialDetail: plan,
      createLineError: const HostError(ApiFailure.unavailable),
      createLineErrorAttempts: 1,
    );
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await _openAddLine(tester, departmentName: 'Engineering');
    await _fillAndSaveLine(tester, headcount: '2', amount: '500.00');

    expect(client.createLineCalls, 1);
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    await _openAddLine(tester, departmentName: 'Engineering');
    await _fillAndSaveLine(tester, headcount: '2', amount: '500.00');

    expect(client.createLineCalls, 2);
    expect(client.lineOperationIds, hasLength(2));
    expect(client.lineOperationIds[0], client.lineOperationIds[1]);
  });
  testWidgets('keeps line creation hidden when only header edit is allowed', (
    tester,
  ) async {
    final plan = _plan(canEdit: true, canCreateLine: false);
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

    expect(find.text('Edit period'), findsOneWidget);
    expect(find.text('Add line'), findsNothing);
  });

  testWidgets('accepts int4 maximum and preserves amount/note precision', (
    tester,
  ) async {
    final plan = _plan(canCreateLine: true);
    final client = _StaffingPlanClientFake(
      plans: [plan],
      initialDetail: plan,
      canCreate: false,
    );
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await _openAddLine(tester, departmentName: 'Engineering');

    final note = List<String>.filled(1000, 'م').join();
    await _fillAndSaveLine(
      tester,
      headcount: '2147483647',
      amount: '9999999999999999.9999',
      note: note,
    );

    expect(client.createLineCalls, 1);
    expect(client.lastLineInput?.plannedHeadcount, 2147483647);
    expect(client.lastLineInput?.budgetAmount, '9999999999999999.9999');
    expect(client.lastLineInput?.needNote, note);
    expect(client.lastLineInput?.needNote?.runes.length, 1000);
  });

  testWidgets('localizes negative and overflow headcount validation', (
    tester,
  ) async {
    final cases = [
      (
        locale: 'ar',
        department: 'الهندسة',
        headcount: '-1',
        error: 'أدخل عدداً صحيحاً غير سالب.',
      ),
      (
        locale: 'fr',
        department: 'Ingénierie',
        headcount: '2147483648',
        error: 'L’effectif ne doit pas dépasser 2 147 483 647.',
      ),
    ];
    for (final item in cases) {
      final plan = _plan(canCreateLine: true);
      final client = _StaffingPlanClientFake(
        plans: [plan],
        initialDetail: plan,
        canCreate: false,
      );
      await tester.pumpWidget(
        _app(client, languageCode: item.locale),
      );
      await tester.pumpAndSettle();
      await _openAddLine(tester, departmentName: item.department);
      await _fillAndSaveLine(tester, headcount: item.headcount);

      expect(find.text(item.error), findsOneWidget);
      expect(client.createLineCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('rejects over-precision and negative budget values', (
    tester,
  ) async {
    for (final amount in [
      '10000000000000000.0000',
      '1.12345',
      '-0.01',
    ]) {
      final plan = _plan(canCreateLine: true);
      final client = _StaffingPlanClientFake(
        plans: [plan],
        initialDetail: plan,
        canCreate: false,
      );
      await tester.pumpWidget(_app(client));
      await tester.pumpAndSettle();
      await _openAddLine(tester, departmentName: 'Engineering');
      await _fillAndSaveLine(tester, amount: amount);

      expect(
        find.text('Enter a non-negative decimal amount.'),
        findsOneWidget,
      );
      expect(client.createLineCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('rejects a note above 1,000 code points in French', (
    tester,
  ) async {
    final plan = _plan(canCreateLine: true);
    final client = _StaffingPlanClientFake(
      plans: [plan],
      initialDetail: plan,
      canCreate: false,
    );
    await tester.pumpWidget(_app(client, languageCode: 'fr'));
    await tester.pumpAndSettle();
    await _openAddLine(tester, departmentName: 'Ingénierie');

    await _fillAndSaveLine(
      tester,
      note: List<String>.filled(1001, 'é').join(),
    );

    expect(
      find.text('La note doit contenir au plus 1 000 caractères.'),
      findsOneWidget,
    );
    expect(client.createLineCalls, 0);
  });

}
