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
  weightPercent: null,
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

  static const _scope = F44GoalScope(
    type: F44GoalScopeType.employee,
    id: 'employee-a',
    label: 'Employee A',
  );

  @override
  Future<List<F44GoalScope>> availableScopes() async => const [_scope];

  @override
  Future<F44GoalListResult> list(F44GoalListFilter filter) async {
    lastFilterScope = filter.scope;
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
  Future<F44GoalRecord> detail(String goalId) async => record;

  @override
  Future<F44GoalHistory> history(String goalId) async => const F44GoalHistory(
    entries: [
      F44GoalAuditEntry(
        kind: 'event',
        action: 'created',
        version: 1,
        occurredAt: '2026-01-01T00:00:00Z',
      ),
    ],
  );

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
