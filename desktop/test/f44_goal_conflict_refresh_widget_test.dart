import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/f44_goal_client.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/presentation/f44_goal_management_page.dart';

F44GoalRecord _goal({
  required String status,
  required int version,
  F44GoalCapabilities capabilities = const F44GoalCapabilities(),
  List<F44GoalResultEntry> actuals = const [],
}) => F44GoalRecord(
  id: 'conflict-goal',
  scope: const F44GoalScope(
    type: F44GoalScopeType.employee,
    id: 'employee-a',
    label: 'Employee A',
  ),
  ownerEmployeeId: 'owner-a',
  ownerLabel: 'Goal owner',
  participantEmployeeIds: const ['participant-a'],
  participantLabels: const ['Participant A'],
  title: 'Reduce response time',
  description: 'Synthetic conflict fixture',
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

class _MutationCall {
  const _MutationCall(this.version, this.operationId);
  final int version;
  final String operationId;
}

class _ConflictRefreshClient implements F44GoalClient {
  _ConflictRefreshClient({required this.record, required this.assignFailure,
    required this.actualFailure});

  F44GoalRecord record;
  final Object? assignFailure;
  final Object? actualFailure;
  int detailCalls = 0;
  int historyCalls = 0;
  bool assignFailureUsed = false;
  bool actualFailureUsed = false;
  final assignCalls = <_MutationCall>[];
  final actualCalls = <_MutationCall>[];

  F44GoalHistory currentHistory = const F44GoalHistory(entries: [
    F44GoalAuditEntry(
      kind: 'event', action: 'created', version: 3,
      occurredAt: '2026-01-01T00:00:00Z',
    ),
  ]);

  @override
  Future<F44GoalRecord> detail(String goalId) async {
    detailCalls++;
    return record;
  }

  @override
  Future<F44GoalHistory> history(String goalId) async {
    historyCalls++;
    return currentHistory;
  }

  @override
  Future<F44GoalMutationResult> assign(String goalId, {
    required int version,
    required String operationId,
  }) async {
    assignCalls.add(_MutationCall(version, operationId));
    if (!assignFailureUsed && assignFailure != null) {
      assignFailureUsed = true;
      if (assignFailure is HostError &&
          (assignFailure as HostError).reason == ApiFailure.conflict) {
        record = _goal(
          status: 'draft', version: version + 1,
          capabilities: const F44GoalCapabilities(canAssign: true),
        );
        currentHistory = _historyAt(version + 1, 'assigned');
      }
      throw assignFailure!;
    }
    record = _goal(status: 'assigned', version: version + 1);
    currentHistory = _historyAt(version + 1, 'assigned');
    return F44GoalMutationResult(
      goalId: goalId, status: 'assigned', version: version + 1,
    );
  }

  @override
  Future<F44GoalMutationResult> recordManualActual(String goalId,
      F44GoalManualActualInput input, {
    required int version,
    required String operationId,
  }) async {
    actualCalls.add(_MutationCall(version, operationId));
    if (!actualFailureUsed && actualFailure != null) {
      actualFailureUsed = true;
      if (actualFailure is HostError &&
          (actualFailure as HostError).reason == ApiFailure.conflict) {
        record = _goal(
          status: 'assigned', version: version + 1,
          capabilities: const F44GoalCapabilities(canSubmitActual: true),
        );
        currentHistory = _historyAt(version + 1, 'actual_conflict_refresh');
      }
      throw actualFailure!;
    }
    final actual = F44GoalResultEntry(
      id: 'actual-refresh', revisionVersion: input.revisionVersion,
      actual: input.actual, source: 'manual', effectiveOn: input.effectiveOn,
      recordedAt: '2026-12-05T00:00:00Z',
    );
    record = _goal(
      status: 'submitted', version: version + 1,
      capabilities: const F44GoalCapabilities(canReview: true),
      actuals: [actual],
    );
    currentHistory = _historyAt(version + 1, 'actual_submitted');
    return F44GoalMutationResult(
      goalId: goalId, status: 'submitted', version: version + 1,
      actualId: actual.id,
    );
  }

  static F44GoalHistory _historyAt(int version, String action) => F44GoalHistory(
    entries: [F44GoalAuditEntry(
      kind: 'event', action: action, version: version,
      occurredAt: '2026-12-05T00:00:00Z',
    )],
  );

  @override
  Future<List<F44GoalScope>> availableScopes() async => const [];
  @override
  Future<F44GoalListResult> list(F44GoalListFilter filter) async =>
      F44GoalListResult(goals: [record], canRead: true, canManage: true, scopes: const []);
  @override
  Future<F44GoalChoices> choices(F44GoalScopeType scopeType, {String? targetId}) async =>
      const F44GoalChoices(targets: [], people: []);
  @override
  Future<F44GoalMutationResult> create(F44GoalRevisionInput input, {required String operationId}) async =>
      throw UnimplementedError();
  @override
  Future<F44GoalMutationResult> revise(String goalId, F44GoalRevisionInput input,
      {required int version, required String operationId}) async => throw UnimplementedError();
  @override
  Future<F44GoalMutationResult> review(String goalId, F44GoalReviewInput input,
      {required int version, required String operationId}) async => throw UnimplementedError();
  @override
  Future<F44GoalMutationResult> close(String goalId,
      {required int version, required String operationId}) async => throw UnimplementedError();
}

Widget _detail(_ConflictRefreshClient client) => MaterialApp(
  home: F44GoalDetailPage(goalId: 'conflict-goal', client: client),
);

Future<void> _enterManualActual(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('f44-goal-record-actual')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('f44-goal-manual-actual-date')), '2026-08-01',
  );
  await tester.enterText(
    find.byKey(const ValueKey('f44-goal-manual-actual-value')), '15',
  );
  await tester.enterText(
    find.byKey(const ValueKey('f44-goal-manual-actual-note')), 'Synthetic source note',
  );
  await tester.tap(find.byKey(const ValueKey('f44-goal-manual-actual-save')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('409 on versioned workflow action refreshes detail/history before a new operation', (tester) async {
    final client = _ConflictRefreshClient(
      record: _goal(status: 'draft', version: 3,
          capabilities: const F44GoalCapabilities(canAssign: true)),
      assignFailure: const HostError(ApiFailure.conflict),
      actualFailure: null,
    );
    await tester.pumpWidget(_detail(client));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('f44-goal-assign')));
    await tester.pumpAndSettle();
    expect(client.assignCalls, hasLength(1));
    expect(client.detailCalls, 2);
    expect(client.historyCalls, 2);
    expect(find.textContaining('Version 4'), findsOneWidget);
    expect(find.byKey(const ValueKey('f44-goal-assign')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('f44-goal-assign')));
    await tester.pumpAndSettle();
    expect(client.assignCalls, hasLength(2));
    expect(client.assignCalls[0].version, 3);
    expect(client.assignCalls[1].version, 4);
    expect(client.assignCalls[1].operationId, isNot(client.assignCalls[0].operationId));
    expect(client.detailCalls, 3);
    expect(client.historyCalls, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('409 on manual actual refreshes detail/history and rotates the version-bound operation', (tester) async {
    final client = _ConflictRefreshClient(
      record: _goal(status: 'assigned', version: 3,
          capabilities: const F44GoalCapabilities(canSubmitActual: true)),
      assignFailure: null,
      actualFailure: const HostError(ApiFailure.conflict),
    );
    await tester.pumpWidget(_detail(client));
    await tester.pumpAndSettle();

    await _enterManualActual(tester);
    expect(client.actualCalls, hasLength(1));
    expect(client.detailCalls, 2);
    expect(client.historyCalls, 2);
    expect(find.textContaining('Version 4'), findsOneWidget);
    expect(find.byKey(const ValueKey('f44-goal-record-actual')), findsOneWidget);

    await _enterManualActual(tester);
    expect(client.actualCalls, hasLength(2));
    expect(client.actualCalls[0].version, 3);
    expect(client.actualCalls[1].version, 4);
    expect(client.actualCalls[1].operationId, isNot(client.actualCalls[0].operationId));
    expect(client.detailCalls, 3);
    expect(client.historyCalls, 3);
    expect(find.textContaining('Actual ID: actual-refresh'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ambiguous transport retry retains operation ID without a premature reload', (tester) async {
    final client = _ConflictRefreshClient(
      record: _goal(status: 'draft', version: 3,
          capabilities: const F44GoalCapabilities(canAssign: true)),
      assignFailure: StateError('synthetic connection loss'),
      actualFailure: null,
    );
    await tester.pumpWidget(_detail(client));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('f44-goal-assign')));
    await tester.pumpAndSettle();
    expect(client.assignCalls, hasLength(1));
    expect(client.detailCalls, 1);
    expect(client.historyCalls, 1);
    expect(find.byKey(const ValueKey('f44-goal-assign')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('f44-goal-assign')));
    await tester.pumpAndSettle();
    expect(client.assignCalls, hasLength(2));
    expect(client.assignCalls[1].operationId, client.assignCalls[0].operationId);
    expect(client.assignCalls[1].version, 3);
    expect(client.detailCalls, 2);
    expect(client.historyCalls, 2);
    expect(tester.takeException(), isNull);
  });
}
