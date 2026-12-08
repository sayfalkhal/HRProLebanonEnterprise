import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/f44_goal_client.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/presentation/f44_goal_management_page.dart';

F44GoalRecord _goal({
  F44GoalCapabilities capabilities = const F44GoalCapabilities(),
  F44GoalScope? scope,
  String status = 'assigned',
  List<F44GoalResultEntry> actuals = const [],
  String? weightPercent,
  int version = 3,
}) => F44GoalRecord(
  id: 'goal-a',
  scope: scope ?? const F44GoalScope(
    type: F44GoalScopeType.employee,
    id: 'employee-a',
    label: 'Employee A',
  ),
  ownerEmployeeId: 'owner-a',
  ownerLabel: 'Goal owner',
  participantEmployeeIds: const ['participant-a'],
  participantLabels: const ['Participant A'],
  title: 'Reduce response time',
  description: 'Documented measure',
  periodStart: '2026-01-01',
  periodEnd: '2026-12-31',
  effectiveFrom: '2026-01-01',
  baseline: '20',
  target: '12',
  unit: 'minutes',
  direction: 'lower_is_better',
  sourceKind: 'manual',
  weightPercent: weightPercent,
  status: status,
  version: version,
  currentRevisionVersion: 2,
  capabilities: capabilities,
  actuals: actuals,
);

class _FakeF44GoalClient implements F44GoalClient {
  F44GoalRecord record = _goal();
  F44GoalRevisionInput? created;
  F44GoalRevisionInput? revised;
  int? revisionVersion;
  String? revisionOperationId;
  String? createOperationId;
  F44GoalManualActualInput? actualInput;
  int? actualVersion;
  String? actualOperationId;
  F44GoalReviewInput? reviewInput;
  int? reviewVersion;
  String? reviewOperationId;
  F44GoalScopeType? choicesScope;
  String? choicesTargetId;
  F44GoalScope? lastFilterScope;
  List<F44GoalScope> scopes = const [_scope, _branchScope, _teamScope];
  final List<Future<F44GoalListResult> Function(F44GoalListFilter)>
      listOverrides = [];
  final List<Future<F44GoalRecord> Function()> detailOverrides = [];
  final List<Future<F44GoalHistory> Function()> historyOverrides = [];

  static const _scope = F44GoalScope(
    type: F44GoalScopeType.employee,
    id: 'employee-a',
    label: 'Employee A',
  );

  static const _branchScope = F44GoalScope(
    type: F44GoalScopeType.branch,
    id: 'branch-b',
    label: 'Branch B',
  );

  static const _teamScope = F44GoalScope(
    type: F44GoalScopeType.team,
    id: 'team-c',
    label: 'Team C',
  );

  @override
  Future<List<F44GoalScope>> availableScopes() async => scopes;

  @override
  Future<F44GoalListResult> list(F44GoalListFilter filter) async {
    lastFilterScope = filter.scope;
    if (listOverrides.isNotEmpty) return listOverrides.removeAt(0)(filter);
    return F44GoalListResult(
      goals: [record],
      canRead: true,
      canManage: filter.scope != null,
      scopes: const [_scope],
    );
  }

  @override
  Future<F44GoalChoices> choices(
    F44GoalScopeType scopeType, {
    String? targetId,
  }) async {
    choicesScope = scopeType;
    choicesTargetId = targetId;
    return const F44GoalChoices(
      targets: [F44GoalChoice(id: 'employee-a', label: 'Employee A')],
      people: [
        F44GoalChoice(id: 'owner-a', label: 'Goal owner'),
        F44GoalChoice(id: 'participant-a', label: 'Participant A'),
      ],
    );
  }

  @override
  Future<F44GoalMutationResult> create(
    F44GoalRevisionInput input, {
    required String operationId,
  }) async {
    created = input;
    createOperationId = operationId;
    record = _goal(status: 'draft', version: 1);
    return const F44GoalMutationResult(goalId: 'goal-a', status: 'draft', version: 1);
  }

  @override
  Future<F44GoalRecord> detail(String goalId) async {
    if (detailOverrides.isNotEmpty) return detailOverrides.removeAt(0)();
    return record;
  }

  @override
  Future<F44GoalHistory> history(String goalId) async {
    if (historyOverrides.isNotEmpty) return historyOverrides.removeAt(0)();
    return const F44GoalHistory(
    entries: [
      F44GoalAuditEntry(
        kind: 'event',
        action: 'created',
        version: 1,
        occurredAt: '2026-01-01T00:00:00Z',
      ),
    ],
    );
  }

  @override
  Future<F44GoalMutationResult> revise(
    String goalId,
    F44GoalRevisionInput input, {
    required int version,
    required String operationId,
  }) async {
    revised = input;
    revisionVersion = version;
    revisionOperationId = operationId;
    record = _goal(
      capabilities: const F44GoalCapabilities(canRevise: true),
      status: record.status,
      version: version + 1,
    );
    return F44GoalMutationResult(goalId: goalId, status: record.status, version: version + 1);
  }

  @override
  Future<F44GoalMutationResult> assign(
    String goalId, {
    required int version,
    required String operationId,
  }) async => F44GoalMutationResult(goalId: goalId, status: 'assigned', version: version + 1);

  @override
  Future<F44GoalMutationResult> recordManualActual(
    String goalId,
    F44GoalManualActualInput input, {
    required int version,
    required String operationId,
  }) async {
    actualInput = input;
    actualVersion = version;
    actualOperationId = operationId;
    final actual = F44GoalResultEntry(
      id: 'actual-a',
      revisionVersion: input.revisionVersion,
      actual: input.actual,
      source: 'manual',
      effectiveOn: input.effectiveOn,
      recordedAt: '2026-08-01T10:00:00Z',
    );
    record = _goal(
      capabilities: const F44GoalCapabilities(canReview: true),
      status: 'submitted',
      actuals: [actual],
      version: version + 1,
    );
    return F44GoalMutationResult(
      goalId: goalId,
      status: 'submitted',
      version: version + 1,
      actualId: actual.id,
    );
  }

  @override
  Future<F44GoalMutationResult> review(
    String goalId,
    F44GoalReviewInput input, {
    required int version,
    required String operationId,
  }) async {
    reviewInput = input;
    reviewVersion = version;
    reviewOperationId = operationId;
    record = _goal(
      capabilities: const F44GoalCapabilities(canSubmitActual: true),
      status: input.decision == F44GoalReviewDecision.reject ? 'assigned' : 'approved',
      actuals: [
        F44GoalResultEntry(
          id: input.actualId,
          revisionVersion: 2,
          actual: '15',
          source: 'manual',
          effectiveOn: '2026-08-01',
          recordedAt: '2026-08-01T10:00:00Z',
          decision: input.decision.name,
        ),
      ],
      version: version + 1,
    );
    return F44GoalMutationResult(goalId: goalId, status: record.status, version: version + 1);
  }

  @override
  Future<F44GoalMutationResult> close(
    String goalId, {
    required int version,
    required String operationId,
  }) async => F44GoalMutationResult(goalId: goalId, status: 'closed', version: version + 1);
}

Widget _app(Widget home, {String locale = 'en'}) => MaterialApp(
  locale: Locale(locale),
  home: home,
);

void main() {
  for (final localeCase in [
    (
      locale: 'ar',
      invalidDecimalMessage: 'أدخل قيمة عشرية صالحة.',
    ),
    (
      locale: 'en',
      invalidDecimalMessage: 'Enter a valid decimal value.',
    ),
    (
      locale: 'fr',
      invalidDecimalMessage: 'Saisissez une valeur décimale valide.',
    ),
  ]) {
    testWidgets(
      'manual actual rejects exponent notation in ${localeCase.locale}',
      (tester) async {
        final client = _FakeF44GoalClient()
          ..record = _goal(
            capabilities: const F44GoalCapabilities(canSubmitActual: true),
          );
        await tester.pumpWidget(
          _app(
            F44GoalDetailPage(goalId: 'goal-a', client: client),
            locale: localeCase.locale,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('f44-goal-record-actual')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('f44-goal-manual-actual-date')),
          '2026-08-01',
        );
        await tester.enterText(
          find.byKey(const ValueKey('f44-goal-manual-actual-value')),
          '1e3',
        );
        await tester.tap(
          find.byKey(const ValueKey('f44-goal-manual-actual-save')),
        );
        await tester.pumpAndSettle();

        expect(find.text(localeCase.invalidDecimalMessage), findsOneWidget);
        expect(client.actualInput, isNull);
        expect(client.actualOperationId, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final localeCase in [
    (
      locale: 'ar',
      employeeScopeLabel: 'موظف',
      invalidDateMessage: 'استخدم التاريخ بصيغة YYYY-MM-DD.',
    ),
    (
      locale: 'en',
      employeeScopeLabel: 'Employee',
      invalidDateMessage: 'Use the YYYY-MM-DD date format.',
    ),
    (
      locale: 'fr',
      employeeScopeLabel: 'Salarié',
      invalidDateMessage: 'Utilisez le format de date AAAA-MM-JJ.',
    ),
  ]) {
    testWidgets(
      'impossible goal period date is blocked in ${localeCase.locale}',
      (tester) async {
        final client = _FakeF44GoalClient();
        await tester.pumpWidget(
          _app(
            F44GoalCreateDialog(client: client),
            locale: localeCase.locale,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('f44-goal-create-scope-type')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(localeCase.employeeScopeLabel).last);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('f44-goal-create-target-scope')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Employee A').last);
        await tester.pumpAndSettle();

        final periodStart = find.byKey(
          const ValueKey('f44-goal-period-start'),
        );
        await tester.ensureVisible(periodStart);
        await tester.enterText(periodStart, '2026-02-30');
        final save = find.byKey(const ValueKey('f44-goal-create-save'));
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();

        expect(find.text(localeCase.invalidDateMessage), findsOneWidget);
        expect(client.created, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('latest exact-scope capability result wins overlapping refreshes', (
    tester,
  ) async {
    final client = _FakeF44GoalClient();
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f44-goal-scope-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employee A').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f44-goal-create')), findsOneWidget);

    final stale = Completer<F44GoalListResult>();
    client.listOverrides
      ..add((_) => stale.future)
      ..add((_) async => F44GoalListResult(
        goals: [client.record],
        canRead: true,
        canManage: false,
        scopes: const [_FakeF44GoalClient._scope],
      ));

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pump();
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);

    stale.complete(F44GoalListResult(
      goals: [client.record],
      canRead: true,
      canManage: true,
      scopes: const [_FakeF44GoalClient._scope],
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sensitive-read access does not imply exact-scope management', (
    tester,
  ) async {
    final client = _FakeF44GoalClient()
      ..listOverrides.add((_) async => F44GoalListResult(
            goals: [_goal()],
            canRead: true,
            canManage: false,
            scopes: const [_FakeF44GoalClient._scope],
          ))
      ..listOverrides.add((_) async => F44GoalListResult(
            goals: [_goal()],
            canRead: true,
            canManage: false,
            scopes: const [_FakeF44GoalClient._scope],
          ));
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f44-goal-scope-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employee A').last);
    await tester.pumpAndSettle();

    expect(find.text('Reduce response time'), findsOneWidget);
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);
    expect(client.lastFilterScope?.id, 'employee-a');
    expect(tester.takeException(), isNull);
  });

  testWidgets('unfiltered capability cannot enable a scoped goal action', (
    tester,
  ) async {
    final client = _FakeF44GoalClient()
      ..listOverrides.add((_) async => F44GoalListResult(
            goals: [_goal()],
            canRead: true,
            // The list is unfiltered; #426 requires an explicit matching
            // scope tuple before the UI can expose scoped management.
            canManage: true,
            scopes: const [_FakeF44GoalClient._scope],
          ));
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client)),
    );
    await tester.pumpAndSettle();

    expect(client.lastFilterScope, isNull);
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('company management uses the explicit company scope capability', (
    tester,
  ) async {
    final client = _FakeF44GoalClient();
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('f44-goal-scope-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Company · Company').last);
    await tester.pumpAndSettle();

    expect(client.lastFilterScope?.type, F44GoalScopeType.company);
    expect(client.lastFilterScope?.id, isNull);
    expect(find.byKey(const ValueKey('f44-goal-create')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch scope switch clears prior manage capability while loading', (
    tester,
  ) async {
    final client = _FakeF44GoalClient()
      ..listOverrides.add((_) async => F44GoalListResult(
            goals: [],
            canRead: false,
            canManage: false,
            scopes: const [_FakeF44GoalClient._scope, _FakeF44GoalClient._branchScope],
          ))
      ..listOverrides.add((_) async => F44GoalListResult(
            goals: [_goal()],
            canRead: true,
            canManage: true,
            scopes: const [_FakeF44GoalClient._scope, _FakeF44GoalClient._branchScope],
          ));
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('f44-goal-scope-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Branch · Branch B').last);
    await tester.pumpAndSettle();
    expect(client.lastFilterScope?.id, 'branch-b');
    expect(find.byKey(const ValueKey('f44-goal-create')), findsOneWidget);

    final pending = Completer<F44GoalListResult>();
    client.listOverrides.add((_) => pending.future);
    await tester.tap(find.byKey(const ValueKey('f44-goal-scope-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employee · Employee A').last);
    await tester.pump();

    expect(client.lastFilterScope?.id, 'employee-a');
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    pending.complete(F44GoalListResult(
      goals: [client.record],
      canRead: true,
      canManage: false,
      scopes: const [_FakeF44GoalClient._scope, _FakeF44GoalClient._branchScope],
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stale authorized detail cannot replace a newer scope denial', (
    tester,
  ) async {
    final client = _FakeF44GoalClient();
    await tester.pumpWidget(
      _app(F44GoalDetailPage(goalId: 'goal-a', client: client)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reduce response time'), findsOneWidget);

    final oldDetail = Completer<F44GoalRecord>();
    final oldHistory = Completer<F44GoalHistory>();
    client.detailOverrides
      ..add(() => oldDetail.future)
      ..add(() async => throw const HostError(ApiFailure.forbidden));
    client.historyOverrides
      ..add(() => oldHistory.future)
      ..add(() async => throw const HostError(ApiFailure.forbidden));

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pump();
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('Goal details could not be loaded.'), findsOneWidget);
    expect(find.text('Reduce response time'), findsNothing);

    oldDetail.complete(client.record);
    oldHistory.complete(const F44GoalHistory(entries: []));
    await tester.pumpAndSettle();
    expect(find.text('Goal details could not be loaded.'), findsOneWidget);
    expect(find.text('Reduce response time'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty goal scope and localized list error are explicit', (
    tester,
  ) async {
    final client = _FakeF44GoalClient()
      ..listOverrides.add((_) async => const F44GoalListResult(
        goals: [],
        canRead: true,
        canManage: false,
        scopes: [_FakeF44GoalClient._scope],
      ));
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client), locale: 'fr'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Aucun objectif dans ce périmètre.'), findsOneWidget);

    client.listOverrides.add((_) async => throw const HostError(ApiFailure.forbidden));
    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client), locale: 'ar'),
    );
    await tester.pumpAndSettle();
    expect(find.text('تعذر تحميل الأهداف. تحقق من نطاق الوصول وحاول مجدداً.'), findsOneWidget);
    expect(find.byKey(const ValueKey('f44-goal-retry')), findsOneWidget);
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('weight stays labeled as metadata without a score or pay effect', (
    tester,
  ) async {
    final client = _FakeF44GoalClient()
      ..record = _goal(weightPercent: '25.50');
    await tester.pumpWidget(
      _app(F44GoalDetailPage(goalId: 'goal-a', client: client)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Weight (metadata only)'), findsOneWidget);
    expect(find.text('25.50%'), findsOneWidget);
    expect(find.textContaining('score'), findsNothing);
    expect(find.textContaining('salary'), findsNothing);
    expect(find.textContaining('payroll'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('team goal revision remains unavailable pending scope-source approval', (
    tester,
  ) async {
    final client = _FakeF44GoalClient()
      ..record = _goal(
        scope: const F44GoalScope(
          type: F44GoalScopeType.team,
          id: 'team-c',
          label: 'Team C',
        ),
        capabilities: const F44GoalCapabilities(canRevise: true),
      );
    await tester.pumpWidget(
      _app(F44GoalDetailPage(goalId: 'goal-a', client: client)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('f44-goal-revise')), findsNothing);
    expect(client.choicesScope, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('goal list localizes and shows authorized scope/state/version', (
    tester,
  ) async {
    final client = _FakeF44GoalClient();
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Goals and KPIs'), findsOneWidget);
    expect(find.text('Reduce response time'), findsOneWidget);
    expect(find.text('Assigned'), findsWidgets);
    expect(find.textContaining('Version 3'), findsOneWidget);
    expect(
      find.text('Different units are not combined into one score.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('f44-goal-create')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('f44-goal-scope-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employee A').last);
    await tester.pumpAndSettle();
    expect(client.lastFilterScope?.id, 'employee-a');
    expect(find.byKey(const ValueKey('f44-goal-create')), findsOneWidget);

    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client), locale: 'ar'),
    );
    await tester.pumpAndSettle();
    expect(find.text('الأهداف ومؤشرات الأداء'), findsOneWidget);
    await tester.pumpWidget(
      _app(F44GoalManagementPage(company: company, client: client), locale: 'fr'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Objectifs et indicateurs'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('create form fixes employee owner to its selected employee', (
    tester,
  ) async {
    final client = _FakeF44GoalClient();
    await tester.pumpWidget(_app(F44GoalCreateDialog(client: client)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f44-goal-create-target-scope')), findsNothing);
    expect(find.byKey(const ValueKey('f44-goal-create-owner')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('f44-goal-create-scope-type')));
    await tester.pumpAndSettle();
    expect(find.text('Team'), findsNothing);
    await tester.tap(find.text('Employee').last);
    await tester.pumpAndSettle();
    expect(client.choicesScope, F44GoalScopeType.employee);
    expect(client.choicesTargetId, isNull);
    await tester.tap(find.byKey(const ValueKey('f44-goal-create-target-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Employee A').last);
    await tester.pumpAndSettle();
    expect(client.choicesTargetId, 'employee-a');
    expect(find.byKey(const ValueKey('f44-goal-create-owner')), findsNothing);
    expect(find.text('Goal owner'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual actual uses current revision and review names exact actual ID', (
    tester,
  ) async {
    final client = _FakeF44GoalClient()
      ..record = _goal(
        capabilities: const F44GoalCapabilities(canSubmitActual: true),
      );
    await tester.pumpWidget(
      _app(F44GoalDetailPage(goalId: 'goal-a', client: client)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f44-goal-record-actual')), findsOneWidget);
    expect(find.text('owner-a'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('f44-goal-record-actual')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('f44-goal-manual-actual-date')), '2026-08-01');
    await tester.enterText(find.byKey(const ValueKey('f44-goal-manual-actual-value')), '15');
    await tester.enterText(find.byKey(const ValueKey('f44-goal-manual-actual-note')), 'Source note');
    await tester.tap(find.byKey(const ValueKey('f44-goal-manual-actual-save')));
    await tester.pumpAndSettle();
    expect(client.actualInput?.actual, '15');
    expect(client.actualInput?.revisionVersion, 2);
    expect(client.actualVersion, 3);
    expect(client.actualOperationId, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(find.textContaining('Actual ID: actual-a'), findsOneWidget);
    expect(find.byKey(const ValueKey('f44-goal-review-actual-a')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('f44-goal-review-actual-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f44-goal-review-decision')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reject').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('f44-goal-review-note')), 'Not ready');
    await tester.tap(find.byKey(const ValueKey('f44-goal-review-confirm')));
    await tester.pumpAndSettle();
    expect(client.reviewInput?.actualId, 'actual-a');
    expect(client.reviewInput?.decision, F44GoalReviewDecision.reject);
    expect(client.reviewVersion, 4);
    expect(client.reviewOperationId, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(find.text('Assigned'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  for (final localeCase in [
    (locale: 'ar', label: 'تاريخ المراجعة'),
    (locale: 'en', label: 'Reviewed'),
    (locale: 'fr', label: 'Examiné'),
  ]) {
    testWidgets(
      'reviewed result displays its timestamp in ${localeCase.locale}',
      (tester) async {
        final client = _FakeF44GoalClient()
          ..record = _goal(
            status: 'approved',
            actuals: const [
              F44GoalResultEntry(
                id: 'actual-reviewed',
                revisionVersion: 2,
                actual: '15',
                source: 'manual',
                effectiveOn: '2026-08-01',
                recordedAt: '2026-08-01T10:00:00Z',
                decision: 'approve',
                reviewedAt: '2026-08-02T12:30:00Z',
              ),
            ],
          );
        await tester.pumpWidget(
          _app(
            F44GoalDetailPage(goalId: 'goal-a', client: client),
            locale: localeCase.locale,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('${localeCase.label}: 2026-08-02T12:30:00Z'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('revision editor preserves fields and uses current version', (
    tester,
  ) async {
    final client = _FakeF44GoalClient()
      ..record = _goal(
        capabilities: const F44GoalCapabilities(canRevise: true),
        status: 'assigned',
        version: 7,
      );
    await tester.pumpWidget(
      _app(F44GoalDetailPage(goalId: 'goal-a', client: client)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f44-goal-revise')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('f44-goal-revise')));
    await tester.pumpAndSettle();
    expect(find.text('Revise goal details'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('f44-goal-effective-from')),
      '2026-06-01',
    );
    await tester.tap(find.byKey(const ValueKey('f44-goal-create-save')));
    await tester.pumpAndSettle();
    expect(client.revised?.title, 'Reduce response time');
    expect(client.revised?.effectiveFrom, '2026-06-01');
    expect(client.revisionVersion, 7);
    expect(client.revisionOperationId, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(tester.takeException(), isNull);
  });
}
