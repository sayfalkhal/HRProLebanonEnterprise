import 'dart:io';

import 'package:test/test.dart';

void main() {
  final data = File('lib/src/data/employee_goals.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_goals_request.dart')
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
  });
}
