import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final first = source.indexOf(start);
  expect(first, isNonNegative, reason: 'missing source start: $start');
  final last = source.indexOf(end, first + start.length);
  expect(last, greaterThan(first), reason: 'missing source boundary: $end');
  return source.substring(first, last);
}

void main() {
  final migration =
      File('../db/migrations/152_recruitment_interviews_evaluations.sql')
          .readAsStringSync();
  final data = File('lib/src/data/recruitment_interviews.dart')
      .readAsStringSync();
  final route = File('lib/src/infrastructure/recruitment_interviews_request.dart')
      .readAsStringSync();
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();

  final scopeAccess = _section(
    migration,
    'CREATE OR REPLACE FUNCTION hr.recruitment_scope_access(',
    'REVOKE ALL ON FUNCTION hr.recruitment_scope_access',
  );
  final policies = _section(
    migration,
    'CREATE POLICY recruitment_interview_read',
    'GRANT SELECT,INSERT,UPDATE ON hr.recruitment_interview TO hr_app;',
  );
  final interviewReadPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_read',
    'CREATE POLICY recruitment_interview_insert',
  );
  final interviewInsertPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_insert',
    'CREATE POLICY recruitment_interview_update',
  );
  final interviewUpdatePolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_update',
    'CREATE POLICY recruitment_interview_evaluator_read',
  );
  final interviewEventReadPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_event_read',
    'CREATE POLICY recruitment_interview_event_insert',
  );
  final interviewEventInsertPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_event_insert',
    'CREATE POLICY recruitment_interview_evaluation_read',
  );
  final evaluationEventReadPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_evaluation_event_read',
    'CREATE POLICY recruitment_interview_evaluation_event_insert',
  );
  final evaluationEventInsertPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_evaluation_event_insert',
    'GRANT SELECT,INSERT,UPDATE ON hr.recruitment_interview TO hr_app;',
  );
  final interviewGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_recruitment_interview()',
    'CREATE TRIGGER recruitment_interview_guard',
  );
  final evaluatorReadPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_evaluator_read',
    'CREATE POLICY recruitment_interview_evaluator_insert',
  );
  final evaluatorInsertPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_evaluator_insert',
    'CREATE POLICY recruitment_interview_event_read',
  );
  final evaluationReadPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_evaluation_read',
    'CREATE POLICY recruitment_interview_evaluation_insert',
  );
  final evaluationInsertPolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_evaluation_insert',
    'CREATE POLICY recruitment_interview_evaluation_update',
  );
  final evaluationUpdatePolicy = _section(
    policies,
    'CREATE POLICY recruitment_interview_evaluation_update',
    'CREATE POLICY recruitment_interview_evaluation_event_read',
  );
  final evaluatorGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_recruitment_interview_evaluator()',
    'CREATE TRIGGER recruitment_interview_evaluator_guard',
  );
  final evaluationGuard = _section(
    migration,
    'CREATE FUNCTION hr.guard_recruitment_interview_evaluation()',
    'CREATE TRIGGER recruitment_interview_evaluation_guard',
  );
  final list = _section(
    data,
    'Future<Map<String,dynamic>> list({',
    'Future<Map<String,dynamic>> evaluations({',
  );
  final evaluations = _section(
    data,
    'Future<Map<String,dynamic>> evaluations({',
    'Future<Map<String,dynamic>> create({',
  );
  final evaluationMutations = _section(
    data,
    'Future<Map<String,dynamic>> _evaluationMutation({',
    'Future<List<String>?> _requestBranches(',
  );
  final interviewCreation = _section(
    data,
    'Future<Map<String,dynamic>> create({',
    'Future<Map<String,dynamic>> reschedule({',
  );
  final interviewReschedule = _section(
    data,
    'Future<Map<String,dynamic>> reschedule({',
    'Future<Map<String,dynamic>> assignEvaluators({',
  );
  final evaluatorAssignment = _section(
    data,
    'Future<Map<String,dynamic>> assignEvaluators({',
    'Future<Map<String,dynamic>> createEvaluation({',
  );
  final scheduleLock = _section(
    data,
    'Future<void> _lockInterviewSchedule(',
    'Future<void> _assertInvitationScheduleAvailable(',
  );
  final invitationScheduleGuard = _section(
    data,
    'Future<void> _assertInvitationScheduleAvailable(',
    'Future<void> _assertAssignedEvaluatorsAvailable(',
  );
  final evaluatorScheduleGuard = _section(
    data,
    'Future<void> _assertAssignedEvaluatorsAvailable(',
    'Future<void> _assertScheduledEvaluatorsAvailable(',
  );
  final rescheduleEvaluatorGuard = _section(
    data,
    'Future<void> _assertScheduledEvaluatorsAvailable(',
    'Future<void> _interviewEvent(',
  );

  group('F11 interview security source contract (NOT RUN)', () {
    test('company and branch access is enforced by RLS and scoped requests', () {
      for (final table in [
        'recruitment_interview',
        'recruitment_interview_evaluator',
        'recruitment_interview_event',
        'recruitment_interview_evaluation',
        'recruitment_interview_evaluation_event',
      ]) {
        expect(migration, contains('ALTER TABLE hr.$table ENABLE ROW LEVEL SECURITY'));
      }
      expect(interviewReadPolicy, contains('company_id,interview_id'));
      expect(interviewReadPolicy, contains('hr.recruitment_interview_access'));
      expect(scopeAccess, contains('hr.can_access_branch(p_company,p_branch,p_permission)'));
      expect(scopeAccess, contains("'recruitment.interview.read'"));
      expect(scopeAccess, contains("'recruitment.interview.assign'"));
      expect(scopeAccess, contains("'recruitment.request.read'"));
      expect(data, contains('hr.recruitment_request_branch_scope('));
      expect(list, contains('i.company_id=CAST(@company AS uuid)'));
      expect(list, contains('i.request_id=CAST(@request AS uuid)'));
      expect(evaluationMutations, contains('r.branch_id::text'));
      expect(evaluationMutations, contains("'recruitment.interview.evaluate'"));
    });

    test('scheduling requires a consumed invitation for the same request and scoped write access', () {
      expect(interviewGuard, contains('FROM hr.recruitment_candidate_invitation'));
      expect(interviewGuard, contains('WHERE company_id=NEW.company_id'));
      expect(interviewGuard, contains('AND request_id=NEW.request_id'));
      expect(interviewGuard, contains('AND invitation_id=NEW.invitation_id'));
      expect(interviewGuard, contains('FOR KEY SHARE'));
      expect(interviewGuard, contains("invitation_status IS DISTINCT FROM 'consumed'"));
      expect(interviewGuard, contains('interview requires a consumed same-request invitation'));

      expect(interviewInsertPolicy, contains('created_by=hr.actor_id()'));
      expect(interviewInsertPolicy, contains('last_changed_by=hr.actor_id()'));
      expect(interviewInsertPolicy, contains(
        "hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage')",
      ));
      expect(interviewInsertPolicy, contains(
        "hr.recruitment_request_has_access(company_id,request_id,'recruitment.interview.assign')",
      ));
      expect(interviewUpdatePolicy, contains(
        "hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage')",
      ));
      expect(interviewUpdatePolicy, contains(
        "hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.assign')",
      ));
      expect(interviewUpdatePolicy, contains('last_changed_by=hr.actor_id()'));
    });

    test('interview and evaluation event RLS is permission and actor scoped', () {
      expect(interviewEventReadPolicy, contains(
        "hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.read')",
      ));
      expect(interviewEventInsertPolicy, contains('actor_id=hr.actor_id()'));
      expect(interviewEventInsertPolicy, contains(
        "hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.assign')",
      ));

      expect(evaluationEventReadPolicy, contains(
        "'recruitment.interview.notes.read'",
      ));
      expect(evaluationEventReadPolicy, contains('e.evaluator_id=hr.actor_id()'));
      expect(evaluationEventReadPolicy, contains(
        "'recruitment.interview.evaluate'",
      ));
      expect(evaluationEventInsertPolicy, contains('actor_id=hr.actor_id()'));
      expect(evaluationEventInsertPolicy, contains('e.evaluator_id=hr.actor_id()'));
      expect(evaluationEventInsertPolicy, contains(
        "'recruitment.interview.evaluate'",
      ));
    });

    test('assigned evaluators can read their schedule; interview list is scoped', () {
      expect(interviewReadPolicy, contains('hr.recruitment_interview_is_evaluator('));
      expect(interviewReadPolicy, contains('hr.actor_id()'));
      expect(interviewReadPolicy, contains("'recruitment.interview.evaluate'"));
      expect(list, contains('hr.recruitment_interview_is_evaluator('));
      expect(list, contains("CAST(@actor AS uuid)"));
      expect(list, contains("'recruitment.interview.evaluate'"));
    });

    test('evaluator roster visibility requires assign or the actor own evaluator scope', () {
      expect(evaluatorReadPolicy, contains(
        "hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.assign')",
      ));
      expect(evaluatorReadPolicy, contains('OR (evaluator_id=hr.actor_id()')); 
      expect(evaluatorReadPolicy, contains('evaluator_id=hr.actor_id()'));
      expect(evaluatorReadPolicy, contains("'recruitment.interview.evaluate'"));
      expect(evaluatorReadPolicy, isNot(contains("'recruitment.interview.read'")));
      expect(evaluatorReadPolicy, isNot(contains("'recruitment.interview.notes.read'")));
    });

    test('confidential notes require explicit notes.read or assigned evaluation scope', () {
      expect(scopeAccess, contains("'recruitment.interview.notes.read'"));
      expect(evaluationReadPolicy, contains(
        "hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.notes.read')",
      ));
      expect(evaluationReadPolicy, contains('evaluator_id=hr.actor_id()'));
      expect(evaluationReadPolicy, contains("'recruitment.interview.evaluate'"));
      expect(evaluations, contains('e.confidential_notes'));
      expect(list, contains("'recruitment.interview.notes.read'"));
      expect(list, isNot(contains('confidential_notes')));
      expect(evaluatorInsertPolicy, contains(
        "hr.recruitment_interview_has_permissions(company_id,interview_id,\n      'recruitment.request.manage','recruitment.interview.assign')",
      ));
    });

    test('only the assigned evaluator can create or change their own draft', () {
      expect(evaluationInsertPolicy, contains('evaluator_id=hr.actor_id()'));
      expect(evaluationInsertPolicy, contains('created_by=hr.actor_id()'));
      expect(evaluationInsertPolicy, contains(
        'hr.recruitment_interview_is_evaluator(company_id,interview_id,hr.actor_id())',
      ));
      expect(evaluationInsertPolicy, contains("'recruitment.interview.evaluate'"));
      expect(evaluationUpdatePolicy, contains('USING (evaluator_id=hr.actor_id()'));
      expect(evaluationUpdatePolicy, contains("status='draft'"));
      expect(evaluationUpdatePolicy, contains('WITH CHECK (evaluator_id=hr.actor_id()'));
      expect(evaluationGuard, contains('NEW.evaluator_id<>actor'));
      expect(evaluationGuard, contains('actor<>OLD.evaluator_id'));
      expect(evaluationGuard, contains("OLD.status<>'draft'"));
      expect(data, contains('evaluator_id=CAST(@actor AS uuid)'));
    });

    test('submitted evaluations are immutable and audit versions are required', () {
      expect(evaluationGuard, contains('submitted evaluations are immutable'));
      expect(evaluationGuard, contains("NEW.status='submitted'"));
      expect(evaluationGuard, contains("OLD.status<>'draft'"));
      expect(migration, contains('recruitment_interview_evaluator_event_fk'));
      expect(migration, contains('DEFERRABLE INITIALLY DEFERRED'));
      expect(migration, contains('interview version lacks audit event'));
      expect(migration, contains('evaluation version lacks audit event'));
      expect(migration, contains('CREATE CONSTRAINT TRIGGER recruitment_interview_audit_required'));
      expect(migration, contains('CREATE CONSTRAINT TRIGGER recruitment_interview_evaluation_audit_required'));
    });

    test('interviews, assignments, evaluations, and audit events cannot be deleted', () {
      expect(evaluatorGuard, contains("IF TG_OP<>'INSERT' THEN"));
      expect(evaluatorGuard, contains('evaluator assignments are append-only'));
      expect(evaluationGuard, contains("IF TG_OP='DELETE' THEN"));
      expect(migration, contains('interviews are archived, not deleted'));
      expect(migration, contains('evaluations are archived, not deleted'));
      expect(migration, contains('interview events are append-only'));
      expect(migration, contains('evaluation events are append-only'));
      for (final table in [
        'recruitment_interview',
        'recruitment_interview_evaluator',
        'recruitment_interview_event',
        'recruitment_interview_evaluation',
        'recruitment_interview_evaluation_event',
      ]) {
        expect(migration, contains('BEFORE INSERT OR UPDATE OR DELETE ON hr.$table'));
      }
    });

    test('routes do not expose candidate profile data or candidate endpoints', () {
      expect(route, contains('/interviews'));
      expect(route, contains('evaluators|evaluations'));
      expect(route, isNot(contains('/candidates')));
      expect(route, isNot(contains('candidate_response')));
      for (final personalField in [
        'candidate_name',
        'candidate_email',
        'candidate_phone',
        'consent_text',
      ]) {
        expect(route, isNot(contains(personalField)));
        expect(migration, isNot(contains(personalField)));
      }
    });

    test('scores remain individual, without a computed aggregate or threshold', () {
      expect(migration, contains('score integer NOT NULL CHECK(score BETWEEN 0 AND 100)'));
      expect(evaluations, contains('e.score'));
      for (final derivedScore in [
        'avg(e.score)',
        'sum(e.score)',
        'average_score',
        'aggregate_score',
        'minimum_score',
        'score_threshold',
      ]) {
        expect(data, isNot(contains(derivedScore)));
        expect(migration, isNot(contains(derivedScore)));
      }
      expect(data, isNot(contains('HAVING')));
    });

    test('interview routes are registered through the authenticated API dispatcher', () {
      expect(api, contains("import '../data/recruitment_interviews.dart';"));
      expect(api, contains("import 'recruitment_interviews_request.dart';"));
      expect(api, contains('_recruitmentInterviewsRequest.handle(request)'));
      expect(route, contains('store.sessionUser(token)'));
    });

    test('evaluator assignments bind to immutable interview audit versions', () {
      expect(migration, contains('event_version integer NOT NULL CHECK(event_version>0)'));
      expect(migration, contains('ADD CONSTRAINT recruitment_interview_evaluator_event_fk'));
      expect(migration, contains(
        'REFERENCES hr.recruitment_interview_event(company_id,interview_id,version)',
      ));
      expect(evaluatorGuard, contains("IF TG_OP<>'INSERT' THEN"));
      expect(data, contains("'event_version':next+1"));
      expect(data, contains("last_change_kind='evaluator_assigned'"));
      expect(data, contains("type:'evaluator_assigned'"));
    });

    test('versioned mutations use idempotency and exact audit events', () {
      expect(data, contains('operations.apply('));
      expect(data, contains('canonicalInput:jsonEncode('));
      expect(data, contains('FOR UPDATE'));
      expect(data, contains('await _interviewEvent('));
      expect(data, contains('await _evaluationEvent('));
      expect(migration, contains('i.last_change_kind=NEW.event_type'));
      expect(migration, contains('e.last_change_kind=NEW.event_type'));
      expect(migration, contains('e.event_type=NEW.last_change_kind'));
      expect(migration, contains('i.last_operation=NEW.operation_id'));
      expect(migration, contains('e.last_operation=NEW.operation_id'));
    });

    test('schedule changes serialize and reject overlapping invitation sessions', () {
      expect(scheduleLock, contains('pg_advisory_xact_lock(hashtextextended('));
      expect(scheduleLock, contains("':recruitment-interview-schedule'"));
      expect(interviewCreation, contains('await _lockInterviewSchedule(tx,company)'));
      expect(interviewCreation, contains('await _assertInvitationScheduleAvailable('));
      expect(interviewReschedule, contains('await _lockInterviewSchedule(tx,company)'));
      expect(interviewReschedule, contains('excludingInterview:interview'));
      expect(interviewReschedule, contains('await _assertInvitationScheduleAvailable('));
      expect(invitationScheduleGuard, contains('i.company_id=CAST(@company AS uuid)'));
      expect(invitationScheduleGuard, contains('i.invitation_id=CAST(@invitation AS uuid)'));
      expect(invitationScheduleGuard, contains('i.starts_at<CAST(@ends AS timestamptz)'));
      expect(invitationScheduleGuard, contains('i.ends_at>CAST(@starts AS timestamptz)'));
      expect(invitationScheduleGuard, contains('throw const OperationConflict()'));
    });

    test('evaluator assignments reject duplicate IDs and overlapping company schedules', () {
      expect(evaluatorAssignment, contains('evaluators.toSet().length!=evaluators.length'));
      expect(evaluatorAssignment, contains('await _lockInterviewSchedule(tx,company)'));
      expect(evaluatorAssignment, contains('await _assertAssignedEvaluatorsAvailable('));
      expect(evaluatorAssignment, contains('ON CONFLICT(company_id,interview_id,evaluator_id) DO NOTHING'));
      expect(evaluatorScheduleGuard, contains('assigned.company_id=CAST(@company AS uuid)'));
      expect(evaluatorScheduleGuard, contains('assigned.evaluator_id=requested.evaluator_id'));
      expect(evaluatorScheduleGuard, contains('other.interview_id=assigned.interview_id'));
      expect(evaluatorScheduleGuard, contains('other.starts_at<CAST(@ends AS timestamptz)'));
      expect(evaluatorScheduleGuard, contains('other.ends_at>CAST(@starts AS timestamptz)'));
      expect(evaluatorScheduleGuard, contains('throw const OperationConflict()'));
      expect(interviewReschedule, contains('await _assertScheduledEvaluatorsAvailable('));
      expect(rescheduleEvaluatorGuard, contains('target.company_id=CAST(@company AS uuid)'));
      expect(rescheduleEvaluatorGuard, contains('assigned.company_id=target.company_id'));
      expect(rescheduleEvaluatorGuard, contains('assigned.interview_id<>target.interview_id'));
    });
  });
}
