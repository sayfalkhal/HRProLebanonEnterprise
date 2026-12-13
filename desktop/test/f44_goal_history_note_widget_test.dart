import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/f44_goal_client.dart';
import 'package:hrpro_desktop/data/f44_goal_history_client.dart';
import 'package:hrpro_desktop/presentation/f44_goal_history_page.dart';

class _HistoryOnlyGoalClient implements F44GoalClient {
  const _HistoryOnlyGoalClient();

  @override
  Future<F44GoalHistory> history(String goalId) async => const F44GoalHistory(
    entries: [
      F44GoalAuditEntry(
        kind: 'actual',
        action: 'actual_reject',
        version: 2,
        occurredAt: '2026-08-02T10:30:00Z',
        summary: '12.50',
        note: 'Please attach the approved source.',
      ),
      F44GoalAuditEntry(
        kind: 'actual',
        action: 'actual_recorded',
        version: 2,
        occurredAt: '2026-08-03T10:30:00Z',
        summary: '13.00',
        note: 'Follow-up result for the same revision.',
      ),
      F44GoalAuditEntry(
        kind: 'event',
        action: 'created',
        version: 1,
        occurredAt: '2026-08-01T10:00:00Z',
        note: '   ',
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
      expected: 'ملاحظة: Please attach the approved source.',
    ),
    (
      locale: const Locale('en'),
      expected: 'Note: Please attach the approved source.',
    ),
    (
      locale: const Locale('fr'),
      expected: 'Note: Please attach the approved source.',
    ),
  ]) {
    testWidgets(
      'shows the authorized server history note in ${localeCase.locale.languageCode}',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: localeCase.locale,
            home: F44GoalHistoryPage(
              goalId: 'goal-a',
              client: F44GoalHistoryClient(const _HistoryOnlyGoalClient()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(localeCase.expected), findsOneWidget);
        expect(
          find.textContaining('Follow-up result for the same revision.'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('f44-goal-history-actual-2-0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('f44-goal-history-actual-2-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('f44-goal-history-note-1-2')),
          findsNothing,
        );
        expect(find.text('actual_reject'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
