import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/f44_goal_client.dart';
import 'package:hrpro_desktop/presentation/f44_goal_management_page.dart';

class _UnknownEnumGoalClient implements F44GoalClient {
  const _UnknownEnumGoalClient();

  @override
  Future<F44GoalRecord> detail(String goalId) async => const F44GoalRecord(
    id: 'goal-a',
    scope: F44GoalScope(
      type: F44GoalScopeType.employee,
      id: 'employee-a',
      label: 'Employee A',
    ),
    ownerEmployeeId: 'employee-a',
    ownerLabel: 'Employee A',
    participantEmployeeIds: [],
    participantLabels: [],
    title: 'Cycle time',
    description: '',
    periodStart: '2026-01-01',
    periodEnd: '2026-12-31',
    effectiveFrom: '2026-01-01',
    baseline: '20',
    target: '12',
    unit: 'minutes',
    direction: 'future_metric_direction',
    sourceKind: 'future_metric_source',
    weightPercent: null,
    status: 'future_goal_status',
    version: 4,
    currentRevisionVersion: 2,
    capabilities: F44GoalCapabilities(),
    actuals: [
      F44GoalResultEntry(
        id: 'actual-a',
        revisionVersion: 2,
        actual: '12.50',
        source: 'future_actual_source',
        effectiveOn: '2026-08-01',
        recordedAt: '2026-08-01T10:00:00Z',
        decision: 'future_review_decision',
      ),
      F44GoalResultEntry(
        id: 'actual-pending',
        revisionVersion: 2,
        actual: '13.00',
        source: 'manual',
        effectiveOn: '2026-08-02',
        recordedAt: '2026-08-02T10:00:00Z',
      ),
    ],
  );

  @override
  Future<F44GoalHistory> history(String goalId) async => const F44GoalHistory(
    entries: [
      F44GoalAuditEntry(
        kind: 'future_history_kind',
        action: 'created',
        version: 1,
        occurredAt: '2026-01-01T10:00:00Z',
      ),
    ],
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final localeCase in [
    (
      locale: const Locale('ar'),
      expected: [
        'حالة غير معروفة',
        'اتجاه غير معروف',
        'قرار غير معروف',
        'بانتظار المراجعة',
      ],
      sourceLabel: 'مصدر غير معروف',
      historyTitle: 'سجل الهدف · تم الإنشاء',
    ),
    (
      locale: const Locale('en'),
      expected: [
        'Unknown status',
        'Unknown direction',
        'Unknown decision',
        'Awaiting review',
      ],
      sourceLabel: 'Unknown source',
      historyTitle: 'Goal history · Created',
    ),
    (
      locale: const Locale('fr'),
      expected: [
        'Statut inconnu',
        'Sens inconnu',
        'Décision inconnue',
        'En attente de revue',
      ],
      sourceLabel: 'Source inconnue',
      historyTitle: 'Historique de l’objectif · Créé',
    ),
  ]) {
    testWidgets(
      'localizes unsupported goal enums in ${localeCase.locale.languageCode}',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: localeCase.locale,
            home: F44GoalDetailPage(
              goalId: 'goal-a',
              client: const _UnknownEnumGoalClient(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        for (final label in localeCase.expected) {
          expect(find.textContaining(label), findsOneWidget);
        }
        expect(find.textContaining(localeCase.sourceLabel), findsNWidgets(2));
        expect(find.text(localeCase.historyTitle), findsOneWidget);
        for (final raw in [
          'future_goal_status',
          'future_metric_direction',
          'future_metric_source',
          'future_actual_source',
          'future_review_decision',
          'future_history_kind',
        ]) {
          expect(find.textContaining(raw), findsNothing);
        }
      },
    );
  }
}
