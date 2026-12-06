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
  final request = File('lib/src/infrastructure/employee_goals_request.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/119_employee_goals.sql')
      .readAsStringSync();

  final actualFields = _section(
    request,
    'Map<String, dynamic> _actualFields(',
    'Map<String, dynamic> _reviewFields(',
  );
  final reviewFields = _section(
    request,
    'Map<String, dynamic> _reviewFields(',
    'List<String> _participants(',
  );
  final actualHandler = _section(
    request,
    "if (request.method == 'POST' && goalId != null && action == 'actuals') {",
    "if (request.method == 'POST' && goalId != null && action == 'review') {",
  );
  final reviewHandler = _section(
    request,
    "if (request.method == 'POST' && goalId != null && action == 'review') {",
    "if (request.method == 'POST' && goalId != null && action == 'close') {",
  );
  final submitActual = _section(
    goals,
    'Future<Map<String, dynamic>> submitActual({',
    'Future<Map<String, dynamic>> review({',
  );
  final revise = _section(
    goals,
    'Future<Map<String, dynamic>> revise({',
    'Future<Map<String, dynamic>> assign({',
  );
  final review = _section(
    goals,
    'Future<Map<String, dynamic>> review({',
    'Future<Map<String, dynamic>> close({',
  );
  final goalMutation = _section(
    goals,
    'Future<Map<String, dynamic>> _applyGoalMutation({',
    'Future<List<String>?> _resolveTargetBranch(',
  );
  final actualGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_employee_goal_actual()',
    'REVOKE ALL ON FUNCTION hr.guard_employee_goal_actual() FROM PUBLIC;',
  );
  final reviewGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_employee_goal_review()',
    'REVOKE ALL ON FUNCTION hr.guard_employee_goal_review() FROM PUBLIC;',
  );
  final goalGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_employee_goal()',
    'REVOKE ALL ON FUNCTION hr.guard_employee_goal() FROM PUBLIC;',
  );
  final revisionGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_employee_goal_revision()',
    'REVOKE ALL ON FUNCTION hr.guard_employee_goal_revision() FROM PUBLIC;',
  );

  group('F44 actual and independent review integrity source invariants (NOT RUN)', () {
    test('actual requests are manual, revision-bound, and use the versioned route', () {
      expect(actualFields, contains("'revision_version','effective_on','actual','source'"));
      expect(actualFields, contains('revisionVersion is! int || revisionVersion < 1'));
      expect(actualFields, contains("if (source != 'manual')"));
      expect(actualFields, contains("_decimalValue(body['actual'], 'actual')"));
      expect(actualFields, contains("_date(body['effective_on'], 'effective_on')"));
      expect(actualHandler, contains('_noQuery(request);'));
      expect(actualHandler, contains('version: expectedVersion(request)'));
      expect(actualHandler, contains('operation: operationId(request)'));
      expect(actualHandler, contains("revisionVersion: fields['revision_version'] as int"));
      expect(actualHandler, contains("actual: fields['actual'] as String"));
    });

    test('actual submission locks the goal and binds status, version, revision, and date', () {
      expect(goalMutation, contains("scopePermissions: const ['employee.manage','employee.read_sensitive']"));
      expect(goalMutation, contains('scopePermissions: scopePermissions'));
      expect(goalMutation, contains('operation: operation'));
      expect(goalMutation, contains('canonicalInput: jsonEncode([action,input])'));
      expect(submitActual, contains("action: 'employee.goal.actual.submit'"));
      expect(submitActual, contains("scopePermissions: const ['employee.manage','employee.read_sensitive']"));
      expect(submitActual, contains('input: [goal,version,revisionVersion,effectiveOn,actual'));
      expect(submitActual, contains('final locked = await _lockGoal(tx, company, goal)'));
      expect(submitActual, contains("locked.status != 'assigned'"));
      expect(submitActual, contains('locked.currentRevision != revisionVersion'));
      expect(submitActual, contains('date.isBefore(DateTime.parse(revision[\'period_start\'] as String))'));
      expect(submitActual, contains('date.isAfter(DateTime.parse(revision[\'period_end\'] as String))'));
      expect(submitActual, contains('date.isBefore(DateTime.parse(revision[\'effective_from\'] as String))'));
      expect(submitActual, contains("'revision': revisionVersion"));
      expect(submitActual, contains("'source': 'manual'"));
      expect(submitActual, contains("'actual_id': actualId"));
      expect(submitActual, contains("'revision_version': revisionVersion"));
    });

    test('database actual guard serializes submissions and enforces exact revision/date/sequence', () {
      expect(actualGuard, contains('NEW.submitted_by IS DISTINCT FROM hr.actor_id()'));
      expect(actualGuard, contains('NEW.operation_id IS DISTINCT FROM'));
      expect(actualGuard, contains("hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.manage')"));
      expect(actualGuard, contains("hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.read_sensitive')"));
      expect(actualGuard, contains("goal_status<>'assigned'"));
      expect(actualGuard, contains('goal_version+1<>NEW.goal_version'));
      expect(actualGuard, contains('current_revision<>NEW.revision'));
      expect(actualGuard, contains('NEW.effective_on NOT BETWEEN period_start AND period_end'));
      expect(actualGuard, contains('NEW.effective_on<revision_effective_from'));
      expect(actualGuard, contains('FOR UPDATE OF g'));
      expect(actualGuard, contains('NEW.actual_sequence<>prior_sequence+1'));
      expect(actualGuard, contains('rv.id IS NULL OR rv.decision=\'approve\''));
      expect(
        migration,
        contains('BEFORE INSERT ON hr.employee_goal_actual\n  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_actual()'),
      );
    });

    test('reviews name the actual and reject stale, duplicate, self, or submitter review', () {
      expect(reviewFields, contains("const keys = {'actual_id','decision','note'}"));
      expect(reviewFields, contains("!{'approve','reject'}.contains(decision)"));
      expect(reviewHandler, contains('actualId: fields[\'actual_id\'] as String'));
      expect(reviewHandler, contains('version: expectedVersion(request)'));
      expect(reviewHandler, contains('operation: operationId(request)'));
      expect(review, contains("action: 'employee.goal.actual.review'"));
      expect(review, contains("scopePermissions: const ['employee.manage','employee.read_sensitive']"));
      expect(review, contains('input: [goal,actualId,version,decision'));
      expect(review, contains("locked.status != 'submitted'"));
      expect(review, contains('actualRows.single[1] == actor'));
      expect(review, contains('if (priorReview.isNotEmpty) throw const OperationConflict()'));
      expect(review, contains('goalCreator.single[0] == actor'));
      expect(review, contains("'actual_id': actualId"));
      expect(review, contains("'decision': decision"));
      expect(review, contains("'reviewed_at': reviewRows.single[0]"));
      expect(reviewGuard, contains('a.id=NEW.actual_id'));
      expect(reviewGuard, contains('a.actual_sequence=(SELECT MAX(latest.actual_sequence)'));
      expect(reviewGuard, contains('NOT EXISTS (SELECT 1 FROM hr.employee_goal_review prior'));
      expect(reviewGuard, contains('FOR UPDATE OF g,a'));
      expect(reviewGuard, contains('NEW.reviewer_id=goal_creator OR NEW.reviewer_id=submitter'));
      expect(reviewGuard, contains('NEW.goal_version<>current_version+1'));
      expect(reviewGuard, contains("hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.manage')"));
      expect(reviewGuard, contains("hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.read_sensitive')"));
      expect(
        migration,
        contains('BEFORE INSERT ON hr.employee_goal_review\n  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_review()'),
      );
    });

    test('rejection preserves append-only actual and allows a new result without reopening revisions', () {
      expect(review, contains("final updatedStatus = decision == 'approve' ? 'approved' : 'assigned'"));
      expect(review, contains("final eventType = decision == 'approve' ? 'review_approved' : 'review_rejected'"));
      expect(review, contains("'actual_id': actualId, 'decision': decision"));
      expect(submitActual, contains('final actualId = _uuidV4()'));
      expect(submitActual, contains('final sequence = await _nextActualSequence(tx, company, goal)'));
      expect(actualGuard, contains('rv.decision=\'approve\''));
      expect(goalGuard, contains("NEW.current_revision=OLD.current_revision+1"));
      expect(goalGuard, contains('EXISTS (SELECT 1 FROM hr.employee_goal_actual a'));
      expect(revisionGuard, contains('EXISTS (SELECT 1 FROM hr.employee_goal_actual a'));
      expect(revise, contains("!{'draft','assigned'}.contains(locked.status)"));
      expect(revise, contains('await _hasActual(tx, company, goal)'));
      expect(migration, contains('CREATE TRIGGER employee_goal_actual_immutable BEFORE UPDATE OR DELETE'));
      expect(migration, contains('CREATE TRIGGER employee_goal_review_immutable BEFORE UPDATE OR DELETE'));
      expect(migration, contains('UNIQUE(company_id,actual_id)'));
    });
  });
}
