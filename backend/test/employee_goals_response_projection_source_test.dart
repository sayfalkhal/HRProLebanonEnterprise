import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final goals = File('lib/src/data/employee_goals.dart').readAsStringSync();
  final collection = _section(
    goals,
    'Future<Map<String, dynamic>> list({',
    'Future<Map<String, dynamic>> detail({',
  );
  final detail = _section(
    goals,
    'Future<Map<String, dynamic>> detail({',
    'Future<Map<String, dynamic>> history({',
  );
  final history = _section(
    goals,
    'Future<Map<String, dynamic>> history({',
    'Future<Map<String, dynamic>> create({',
  );
  final revisionDetail = _section(
    goals,
    'Future<Map<String, dynamic>> _revisionDetail(',
    'Future<Map<String, dynamic>> _revisionMap(',
  );
  final revisionMap = _section(
    goals,
    'Future<Map<String, dynamic>> _revisionMap(',
    'Future<List<String>> _participantIds(',
  );
  final actualDetails = _section(
    goals,
    'Future<List<Map<String, dynamic>>> _actualDetails(',
    'Future<List<int>> _encryptText(',
  );

  group('F44 goal response projection source invariants (NOT RUN)', () {
    test('collection summary omits effective_from', () {
      final serializedGoals = _section(collection, "'goals': [", "'capabilities': {");
      expect(collection, isNot(contains('r.effective_from')));
      expect(serializedGoals, isNot(contains("'effective_from':")));
      for (final field in [
        'id',
        'scope_kind',
        'scope_id',
        'owner_employee_id',
        'status',
        'version',
        'current_revision',
        'period_start',
        'period_end',
        'title',
        'unit',
        'direction',
      ]) {
        expect(serializedGoals, contains("'$field':"));
      }
    });

    test('detail omits outer metadata but preserves creator-derived can_review', () {
      final serializedGoal = _section(detail, "'goal': {", "'capabilities': {");
      final serializedCapabilities = _section(
        detail,
        "'capabilities': {",
        '    };\n  });',
      );
      final goalKeys = RegExp(r"'([a-z_]+)':")
          .allMatches(serializedGoal)
          .map((match) => match.group(1))
          .toList();
      final capabilityKeys = RegExp(r"'(can_[a-z_]+)':")
          .allMatches(serializedCapabilities)
          .map((match) => match.group(1))
          .toList();
      expect(detail, contains('created_by::text'));
      expect(detail, contains('row[8] != actor'));
      expect(
        goalKeys,
        equals([
          'id',
          'scope_kind',
          'scope_id',
          'owner_employee_id',
          'participant_employee_ids',
          'status',
          'version',
          'current_revision',
          'actuals',
        ]),
      );
      expect(
        capabilityKeys,
        equals([
          'can_revise',
          'can_assign',
          'can_submit_actual',
          'can_review',
          'can_close',
        ]),
      );
      expect(serializedGoal, contains("'current_revision': revision"));
      expect(serializedGoal, isNot(contains("'created_by':")));
      expect(serializedGoal, isNot(contains("'created_at':")));
      expect(serializedGoal, isNot(contains("'updated_at':")));
      expect(detail, contains("'can_review': canReview"));
    });

    test('current revision effective_from and contractual history timestamps remain', () {
      final revisionHistoryQuery = _section(
        history,
        'SELECT revision,title_ciphertext,description_ciphertext,',
        'FROM hr.employee_goal_revision',
      );
      final eventHistoryQuery = _section(
        history,
        'SELECT version,event_type,actor_id::text,details,occurred_at::text',
        'FROM hr.employee_goal_event',
      );
      final actualQuery = _section(
        actualDetails,
        'SELECT a.id::text,a.revision,a.effective_on::text,a.actual::text,',
        'FROM hr.employee_goal_actual a',
      );
      expect(detail, contains("'current_revision': revision"));
      expect(revisionDetail, contains('effective_from::text'));
      expect(revisionMap, contains("'effective_from': row[5]"));

      expect(
        revisionHistoryQuery,
        contains('''SELECT revision,title_ciphertext,description_ciphertext,
          period_start::text,period_end::text,effective_from::text,baseline::text,
          target::text,unit,direction,source_kind,weight_percent::text,
          owner_employee_id::text,created_by::text,created_at::text'''),
      );
      expect(history, contains("'recorded_at': row[14]"));
      expect(eventHistoryQuery, contains('occurred_at::text'));
      expect(history, contains("'occurred_at': row[4]"));
      expect(
        actualQuery,
        contains('''SELECT a.id::text,a.revision,a.effective_on::text,a.actual::text,
        a.source_kind,a.source_reference,a.note_ciphertext,a.submitted_by::text,
        a.submitted_at::text,r.decision,r.reviewer_id::text,r.reviewed_at::text,
        r.note_ciphertext,rev.owner_employee_id::text'''),
      );
      expect(actualDetails, contains("'submitted_at': row[8]"));
      expect(actualDetails, contains("'reviewed_at': row[11]"));
    });
  });
}
