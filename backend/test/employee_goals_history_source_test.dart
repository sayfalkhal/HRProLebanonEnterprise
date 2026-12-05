import 'dart:io';

import 'package:test/test.dart';

void main() {
  final data = File('lib/src/data/employee_goals.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_goals_request.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/119_employee_goals.sql')
      .readAsStringSync();

  final historyStart = data.indexOf('Future<Map<String, dynamic>> history({');
  final historyEnd = data.indexOf(
    'Future<Map<String, dynamic>> create({',
    historyStart,
  );
  final history = data.substring(historyStart, historyEnd);
  final actualStart = data.indexOf(
    'Future<List<Map<String, dynamic>>> _actualDetails(',
  );
  final actualEnd = data.indexOf(
    'Future<List<int>> _encryptText(',
    actualStart,
  );
  final actualProjection = data.substring(actualStart, actualEnd);
  final reviewStart = data.indexOf('Future<Map<String, dynamic>> review({');
  final reviewEnd = data.indexOf(
    'Future<Map<String, dynamic>> close({',
    reviewStart,
  );
  final reviewMutation = data.substring(reviewStart, reviewEnd);

  group('F44 goal history source contract', () {
    test('public history route returns the history envelope for exact goal scope', () {
      expect(
        request,
        contains("request.method == 'GET' && goalId != null && action == 'history'"),
      );
      expect(request, contains('_noQuery(request);'));
      expect(
        request,
        contains('await goals.history(actor: actor, company: company, goal: goalId)'),
      );
      expect(request, contains('jsonReply(request.response, 200'));
      expect(history, contains('required String actor'));
      expect(history, contains('required String company'));
      expect(history, contains('required String goal'));
      expect(
        history,
        contains('WHERE company_id=CAST(@company AS uuid) AND id=CAST(@goal AS uuid)'),
      );
      expect(history, contains("return {'history': historyItems};"));
    });

    test('history contains revision, event, and actual entries only', () {
      final kinds = RegExp(r"'kind': '([^']+)'")
          .allMatches(history)
          .map((match) => match.group(1))
          .toList();
      expect(kinds, ['revision', 'event', 'actual']);
      expect(history, isNot(contains("'kind': 'review'")));
      expect(
        history,
        contains("historyItems.sort((left, right) => _historyTime(left).compareTo(_historyTime(right)))"),
      );
    });

    test('review decisions stay attached to their actual and event', () {
      expect(actualProjection, contains('LEFT JOIN hr.employee_goal_review r'));
      expect(actualProjection, contains("'actual_id': row[0]"));
      expect(actualProjection, contains("'decision': row[9]"));
      expect(actualProjection, contains("'reviewer_id': row[10]"));
      expect(actualProjection, contains("'reviewed_at': row[11]"));
      expect(actualProjection, contains("'review_note': await _decryptText("));
      expect(history, contains("historyItems.add({'kind': 'actual', ...row})"));
      expect(history, isNot(contains("'kind': 'review'")));

      expect(reviewMutation, contains("'review_approved' : 'review_rejected'"));
      expect(
        reviewMutation,
        contains("{'actual_id': actualId, 'decision': decision}"),
      );
      expect(reviewMutation, contains("'reviewed_at': reviewRows.single[0]"));
      expect(reviewMutation, contains("'reviewed_by': actor"));
    });

    test('sensitive history reads are protected by goal-scoped RLS', () {
      final helperStart = migration.indexOf(
        'CREATE FUNCTION hr.employee_goal_has_access(',
      );
      final helperEnd = migration.indexOf(
        'CREATE FUNCTION hr.employee_goal_team_branch(',
        helperStart,
      );
      final accessHelper = migration.substring(helperStart, helperEnd);
      expect(accessHelper, contains('RETURNS boolean'));
      expect(accessHelper, contains('SECURITY DEFINER'));
      expect(accessHelper, contains("p_permission NOT IN ('employee.manage','employee.read_sensitive')"));
      expect(accessHelper, contains('g.company_id=p_company_id AND g.id=p_goal_id'));
      expect(accessHelper, contains("WHEN g.scope_kind='employee'"));
      expect(accessHelper, contains("WHEN g.scope_kind='team'"));
      expect(accessHelper, contains("WHEN g.scope_kind='branch'"));
      expect(accessHelper, contains("WHEN g.scope_kind='company' THEN hr.can_access(g.company_id,p_permission)"));
      expect(accessHelper, contains('REVOKE ALL ON FUNCTION hr.employee_goal_has_access(uuid,uuid,text) FROM PUBLIC'));

      for (final table in [
        'employee_goal',
        'employee_goal_revision',
        'employee_goal_revision_participant',
        'employee_goal_actual',
        'employee_goal_review',
        'employee_goal_event',
      ]) {
        expect(migration, contains('ALTER TABLE hr.$table ENABLE ROW LEVEL SECURITY'));
      }
      for (final policy in [
        'employee_goal_read',
        'employee_goal_revision_read',
        'employee_goal_participant_read',
        'employee_goal_actual_read',
        'employee_goal_review_read',
        'employee_goal_event_read',
      ]) {
        final start = migration.indexOf('CREATE POLICY $policy ');
        expect(start, isNonNegative, reason: 'missing $policy');
        final end = migration.indexOf(';', start);
        final definition = migration.substring(start, end);
        expect(definition, contains('FOR SELECT'));
        expect(definition, contains("'employee.read_sensitive'"));
        expect(definition, contains('hr.employee_goal_has_access'));
      }
    });
  });
}
