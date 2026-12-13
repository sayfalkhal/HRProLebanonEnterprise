Warning: truncated output (original token count: 6358)
Total output lines: 559

import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class RecruitmentInterviews {
  RecruitmentInterviews(this.pool) : operations=IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String,dynamic>> list({
    required String actor,required String company,required String request,
  }) => pool.runTx((tx) async {
    await _setActor(tx,actor);
    final access=await tx.execute(Sql.named('''
      SELECT hr.recruitment_request_has_access(
          CAST(@company AS uuid),CAST(@request AS uuid),'recruitment.interview.read')
        OR hr.recruitment_request_has_access(
          CAST(@company AS uuid),CAST(@request AS uuid),'recruitment.interview.assign')
        OR hr.recruitment_request_has_access(
          CAST(@company AS uuid),CAST(@request AS uuid),'recruitment.interview.notes.read')
        OR EXISTS(
          SELECT 1 FROM hr.recruitment_interview i
          WHERE i.company_id=CAST(@company AS uuid)
            AND i.request_id=CAST(@request AS uuid)
            AND hr.recruitment_interview_is_evaluator(
              i.company_id,i.interview_id,CAST(@actor AS uuid))
            AND hr.recruitment_interview_access(
              i.company_id,i.interview_id,'recruitment.interview.evaluate')
        )
    '''),parameters:{'company':company,'request':request,'actor':actor});
    if(access.isEmpty || access.single[0]!=true) throw const OperationDenied();
    final rows=await tx.execute(Sql.named('''
      SELECT i.interview_id::text,i.request_id::text,i.invitation_id::text,
        i.starts_at::text,i.ends_at::text,i.status,i.version,
        i.created_by::text,i.created_at::text,i.updated_at::text,
        COALESCE(jsonb_agg(jsonb_build_object(
          'evaluator_id',e.evaluator_id::text,'assigned_by',e.assigned_by::text,
          'assigned_at',e.assigned_at::text)) FILTER(WHERE e.evaluator_id IS NOT NULL),
          '[]'::jsonb)::text AS evaluators
      FROM hr.recruitment_interview i
      LEFT JOIN hr.recruitment_interview_evaluator e
        ON e.company_id=i.company_id AND e.interview_id=i.interview_id
      WHERE i.company_id=CAST(@company AS uuid)
        AND i.request_id=CAST(@request AS uuid)
      GROUP BY i.company_id,i.interview_id
      ORDER BY i.starts_at,i.interview_id
    '''),parameters:{'company':company,'request':request});
    return {'items':[for(final row in rows) row.toColumnMap()]};
  });

  Future<Map<String,dynamic>> evaluations({
    required String actor,required String company,required String request,
    required String interview,
  }) => pool.runTx((tx) async {
    await _setActor(tx,actor);
    final rows=await tx.execute(Sql.named('''
      SELECT e.evaluation_id::text,e.interview_id::text,e.evaluator_id::text,
        e.score,e.confidential_notes,e.status,e.submitted_at::text,e.version,
        e.created_at::text,e.updated_at::text
      FROM hr.recruitment_interview_evaluation e
      JOIN hr.recruitment_interview i
        ON i.company_id=e.company_id AND i.interview_id=e.interview_id
      WHERE e.company_id=CAST(@company AS uuid)
        AND i.request_id=CAST(@request AS uuid)
        AND i.interview_id=CAST(@interview AS uuid)
      ORDER BY e.evaluator_id
    '''),parameters:{'company':company,'request':request,'interview':interview});
    return {'items':[for(final row in rows) row.toColumnMap()]};
  });

  Future<Map<String,dynamic>> create({
    required String actor,required String company,required String request,
    required String invitation,required String startsAt,required String endsAt,
    required String operation,
  }) => operations.apply(
    actor:actor,company:company,operation:operation,
    permission:'recruitment.interview.assign',
    scopePermissions:const [
      'recruitment.request.manage','recruitment.interview.assign',
    ],
    canonicalInput:jsonEncode([
      'recruitment_interview.schedule',request,invitation,startsAt,endsAt,
    ]),
    resolveScopeBranches:(tx)=>_requestBranches(
      tx,company,request,'recruitment.request.manage',
    ),
    mutate:(tx) async {
      await _lockInterviewSchedule(tx,company);
      await _assertInvitationScheduleAvailable(
        tx,company:company,invitation:invitation,
        startsAt:startsAt,endsAt:endsAt,
      );
      final rows=await tx.execute(Sql.named('''
        INSERT INTO hr.recruitment_interview(
          company_id,request_id,invitation_id,starts_at,ends_at,status,version,
          last_change_kind,created_by,last_changed_by,created_operation,last_operation)
        VALUES(CAST(@company AS uuid),CAST(@request AS uuid),
          CAST(@invitation AS uuid),CAST(@starts AS timestamptz),
          CAST(@ends AS timestamptz),'scheduled',1,'scheduled',
          CAST(@actor AS uuid),CAST(@actor AS uuid),
          CAST(@operation AS uuid),CAST(@operation AS uuid))
        RETURNING interview_id::text,request_id::text,invitation_id::text,
          starts_at::text,ends_at::text,status,version,created_by::text,
          created_at::text,updated_at::text
      '''),parameters:{
        'company':company,'request':request,'invitation':invitation,
        'starts':startsAt,'ends':endsAt,'actor':actor,'operation':operation,
      });
      if(rows.isEmpty) throw const OperationDenied();
      final interview=rows.single.toColumnMap();
      await _interviewEvent(tx,company:company,
        interview:interview['interview_id'] as String,version:1,
        type:'scheduled',actor:actor,operation:operation);
      return interview;
    },
  );

  Future<Map<String,dynamic>> reschedule({
    required String actor,required String company,required String request,
    required String interview,required int version,required String startsAt,
    required String endsAt,required String operation,
  }) => operations.apply(
    actor:actor,company:company,operation:operation,
    permission:'recruitment.interview.assign',
    scopePermissions:const [
      'recruitment.request.manage','recruitment.interview.assign',
    ],
    canonicalInput:jsonEncode([
      'recruitment_interview.reschedule',request,interview,version,startsAt,endsAt,
    ]),
    resolveScopeBranches:(tx)=>_requestBranches(
      tx,company,request,'recruitment.request.manage',
    ),
    mutate:(tx) async {
      await _lockInterviewSchedule(tx,company);
      final current=await tx.execute(Sql.named('''
        SELECT version,invitation_id::text FROM hr.recruitment_interview
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid)
          AND interview_id=CAST(@interview AS uuid)
        FOR UPDATE
      '''),parameters:{'company':company,'request':request,'interview':interview});
      if(current.isEmpty) throw const OperationDenied();
      if(current.single[0]!=version || version>=2147483647) {
        throw const OperationConflict();
      }
      final invitation=current.single[1] as String;
      await _assertInvitationScheduleAvailable(
        tx,company:company,invitation:invitation,startsAt:startsAt,
        endsAt:endsAt,excludingInterview:interview,
      );
      await _assertScheduledEvaluatorsAvailable(
        tx,company:company,interview:interview,
        startsAt:startsAt,endsAt:endsAt,
      );
      final rows=await tx.execute(Sql.named('''
        UPDATE hr.recruitment_interview
        SET starts_at=CAST(@starts AS timestamptz),
          ends_at=CAST(@ends AS timestamptz),version=version+1,
          last_change_kind='schedule_updated',last_changed_by=CAST(@actor AS uuid),
          last_operation=CAST(@operation AS uuid),updated_at=now()
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid)
          AND interview_id=CAST(@interview AS uuid) AND version=@version
        RETURNING interview_id::text,request_id::text,invitation_id::text,
          starts_at::text,ends_at::text,status,version,created_by::text,
          created_at::text,updated_at::text
      '''),parameters:{
        'starts':startsAt,'ends':endsAt,'actor':actor,'operation':operation,
        'company':company,'request':request,'interview':interview,'version':version,
      });
      if(rows.isEmpty) throw const OperationConflict();
      final result=rows.single.toColumnMap();
      await _interviewEvent(tx,company:company,interview:interview,
        version:version+1,type:'schedule_updated',actor:actor,operation:operation);
      return result;
    },
  );

  Future<Map<String,dynamic>> assignEvaluators({
    required String actor,required String company,required String request,
    required String interview,required int version,required List<String> evaluators,
    required String operation,
  }) => operations.apply(
    actor:actor,company:company,operation:operation,
    permission:'recruitment.interview.assign',
    scopePermissions:const [
      'recruitment.request.manage','recruitment.interview.assign',
    ],
    canonicalInput:jsonEncode([
      'recruitment_interview.assign_evaluators',request,interview,version,evaluators,
    ]),
    resolveScopeBranches:(tx)=>_requestBranches(
      tx,company,request,'recruitment.request.manage',
    ),
    mutate:(tx) async {
      if(evaluators.toSet().length!=evaluators.length) {
        throw const OperationConflict();
      }
      await _lockInterviewSchedule(tx,company);
      final current=await tx.execute(Sql.named('''
        SELECT version,starts_at::text,ends_at::text
        FROM hr.recruitment_interview
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid)
          AND interview_id=CAST(@interview AS uuid)
        FOR UPDATE
      '''),parameters:{'company':company,'request':request,'interview':interview});
      if(current.isEmpty) throw const OperationDenied();
      if(current.single[0]!=version || evaluators.length>2147483647-version) {
        throw const OperationConflict();
      }
      await _assertAssignedEvaluatorsAvailable(
        tx,company:company,interview:interview,evaluatorIds:evaluators,
        startsAt:current.single[1] as String,
        endsAt:current.single[2] as String,
      );
      final assigned=[];
      var next=version;
      for(final evaluator in evaluators) {
        final changed=await tx.execute(Sql.named('''
          INSERT INTO hr.recruitment_interview_evaluator(
            company_id,interview_id,evaluator_id,event_version,assigned_by,operation_id)
          VALUES(CAST(@company AS uuid),CAST(@interview AS uuid),
            CAST(@evaluator AS uuid),@event_version,CAST(@actor AS uuid),
            CAST(@operation AS uuid))
          ON CONFLICT(company_id,interview_id,evaluator_id) DO NOTHING
          RETURNING evaluator_id::text,assigned_by::text,assigned_at::text
        '''),parameters:{
          'company':company,'interview':interview,'evaluator':evaluator,
          'event_version':next+1,'actor':actor,'operation':operation,
        });
        if(changed.isEmpty) throw const OperationConflict();
        final update=await tx.execute(Sql.named('''
          UPDATE hr.recruitment_interview SET version=version+1,
            last_change_kind='evaluator_assigned',
            last_changed_by=CAST(@actor AS uuid),
            last_operation=CAST(@operation AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND interview_id=CAST(@interview AS uuid) AND version=@version
          RETURNING version
        '''),parameters:{
          'company':company,'interview':interview,'actor':actor,
          'operation':operation,'version':next,
        });
        if(update.isEmpty) throw const OperationConflict();
        next=update.single[0] as int;
        await _interviewEvent(tx,company:company,interview:interview,
          version:next,type:'evaluator_assigned',actor:actor,operation:operation);
        assigned.add(changed.single.toColumnMap());
      }
      return {'interview_id':interview,'version':next,'eva…358 tokens truncated…     final result=rows.single.toColumnMap();
      await _evaluationEvent(tx,company:company,
        evaluation:result['evaluation_id'] as String,version:1,
        type:'evaluation_created',actor:actor,operation:operation);
      return result;
    },
  );

  Future<Map<String,dynamic>> updateEvaluation({
    required String actor,required String company,required String request,
    required String interview,required String evaluation,required int version,
    required int score,required String notes,required String operation,
  }) => _evaluationMutation(
    actor:actor,company:company,request:request,interview:interview,
    operation:operation,
    input:['recruitment_interview_evaluation.update',request,interview,evaluation,version,score,notes],
    mutate:(tx) async {
      final current=await tx.execute(Sql.named('''
        SELECT version,status FROM hr.recruitment_interview_evaluation
        WHERE company_id=CAST(@company AS uuid)
          AND interview_id=CAST(@interview AS uuid)
          AND evaluation_id=CAST(@evaluation AS uuid)
        FOR UPDATE
      '''),parameters:{'company':company,'interview':interview,'evaluation':evaluation});
      if(current.isEmpty) throw const OperationDenied();
      if(current.single[0]!=version || version>=2147483647 ||
          current.single[1]!='draft') {
        throw const OperationConflict();
      }
      final rows=await tx.execute(Sql.named('''
        UPDATE hr.recruitment_interview_evaluation
        SET score=@score,confidential_notes=@notes,version=version+1,
          last_change_kind='draft_updated',last_changed_by=CAST(@actor AS uuid),
          last_operation=CAST(@operation AS uuid),updated_at=now()
        WHERE company_id=CAST(@company AS uuid)
          AND interview_id=CAST(@interview AS uuid)
          AND evaluation_id=CAST(@evaluation AS uuid)
          AND evaluator_id=CAST(@actor AS uuid) AND status='draft' AND version=@version
        RETURNING evaluation_id::text,interview_id::text,evaluator_id::text,
          score,confidential_notes,status,version,created_at::text,updated_at::text
      '''),parameters:{
        'score':score,'notes':notes,'actor':actor,'operation':operation,
        'company':company,'interview':interview,'evaluation':evaluation,'version':version,
      });
      if(rows.isEmpty) throw const OperationConflict();
      final result=rows.single.toColumnMap();
      await _evaluationEvent(tx,company:company,evaluation:evaluation,
        version:version+1,type:'draft_updated',actor:actor,operation:operation);
      return result;
    },
  );

  Future<Map<String,dynamic>> submitEvaluation({
    required String actor,required String company,required String request,
    required String interview,required String evaluation,required int version,
    required String operation,
  }) => _evaluationMutation(
    actor:actor,company:company,request:request,interview:interview,
    operation:operation,
    input:['recruitment_interview_evaluation.submit',request,interview,evaluation,version],
    mutate:(tx) async {
      final current=await tx.execute(Sql.named('''
        SELECT version,status FROM hr.recruitment_interview_evaluation
        WHERE company_id=CAST(@company AS uuid)
          AND interview_id=CAST(@interview AS uuid)
          AND evaluation_id=CAST(@evaluation AS uuid)
        FOR UPDATE
      '''),parameters:{'company':company,'interview':interview,'evaluation':evaluation});
      if(current.isEmpty) throw const OperationDenied();
      if(current.single[0]!=version || version>=2147483647 ||
          current.single[1]!='draft') {
        throw const OperationConflict();
      }
      final rows=await tx.execute(Sql.named('''
        UPDATE hr.recruitment_interview_evaluation
        SET status='submitted',submitted_at=now(),version=version+1,
          last_change_kind='submitted',last_changed_by=CAST(@actor AS uuid),
          last_operation=CAST(@operation AS uuid),updated_at=now()
        WHERE company_id=CAST(@company AS uuid)
          AND interview_id=CAST(@interview AS uuid)
          AND evaluation_id=CAST(@evaluation AS uuid)
          AND evaluator_id=CAST(@actor AS uuid) AND status='draft' AND version=@version
        RETURNING evaluation_id::text,interview_id::text,evaluator_id::text,
          score,confidential_notes,status,submitted_at::text,version,
          created_at::text,updated_at::text
      '''),parameters:{
        'actor':actor,'operation':operation,'company':company,
        'interview':interview,'evaluation':evaluation,'version':version,
      });
      if(rows.isEmpty) throw const OperationConflict();
      final result=rows.single.toColumnMap();
      await _evaluationEvent(tx,company:company,evaluation:evaluation,
        version:version+1,type:'submitted',actor:actor,operation:operation);
      return result;
    },
  );

  Future<Map<String,dynamic>> _evaluationMutation({
    required String actor,required String company,required String request,
    required String interview,required String operation,required List<Object?> input,
    required Future<Map<String,dynamic>> Function(Session tx) mutate,
  }) => operations.apply(
    actor:actor,company:company,operation:operation,
    permission:'recruitment.interview.evaluate',
    scopePermissions:const ['recruitment.interview.evaluate'],
    canonicalInput:jsonEncode(input),
    resolveScopeBranches:(tx) async {
      final rows=await tx.execute(Sql.named('''
        SELECT r.branch_id::text
        FROM hr.recruitment_interview i
        JOIN hr.recruitment_request r
          ON r.company_id=i.company_id AND r.id=i.request_id
        WHERE i.company_id=CAST(@company AS uuid)
          AND i.request_id=CAST(@request AS uuid)
          AND i.interview_id=CAST(@interview AS uuid)
          AND hr.recruitment_scope_access(
            r.company_id,r.branch_id,'recruitment.interview.evaluate')
      '''),parameters:{'company':company,'request':request,'interview':interview});
      if(rows.isEmpty) throw const OperationDenied();
      final branch=rows.single[0] as String?;
      return branch==null?null:[branch];
    },
    mutate:mutate,
  );

  Future<List<String>?> _requestBranches(
    Session tx,String company,String request,String permission,
  ) async {
    final rows=await tx.execute(Sql.named('''
      SELECT branch_id::text FROM hr.recruitment_request_branch_scope(
        CAST(@company AS uuid),CAST(@request AS uuid),@permission)
    '''),parameters:{
      'company':company,'request':request,'permission':permission,
    });
    if(rows.isEmpty) throw const OperationDenied();
    final branch=rows.single[0] as String?;
    return branch==null?null:[branch];
  }

  Future<void> _lockInterviewSchedule(Session tx,String company) async {
    await tx.execute(Sql.named('''
      SELECT pg_advisory_xact_lock(hashtextextended(
        CAST(CAST(@company AS uuid) AS text)||':recruitment-interview-schedule',0))
    '''),parameters:{'company':company});
  }

  Future<void> _assertInvitationScheduleAvailable(
    Session tx,{
    required String company,required String invitation,
    required String startsAt,required String endsAt,
    String? excludingInterview,
  }
  ) async {
    final conflicts=await tx.execute(Sql.named('''
      SELECT EXISTS(
        SELECT 1 FROM hr.recruitment_interview i
        WHERE i.company_id=CAST(@company AS uuid)
          AND i.invitation_id=CAST(@invitation AS uuid)
          AND i.status='scheduled'
          AND i.starts_at<CAST(@ends AS timestamptz)
          AND i.ends_at>CAST(@starts AS timestamptz)
          AND (CAST(@excluding_interview AS uuid) IS NULL
            OR i.interview_id<>CAST(@excluding_interview AS uuid))
      )
    '''),parameters:{
      'company':company,'invitation':invitation,
      'starts':startsAt,'ends':endsAt,
      'excluding_interview':excludingInterview,
    });
    if(conflicts.isNotEmpty && conflicts.single[0]==true) {
      throw const OperationConflict();
    }
  }

  Future<void> _assertAssignedEvaluatorsAvailable(
    Session tx,{
    required String company,required String interview,
    required List<String> evaluatorIds,
    required String startsAt,required String endsAt,
  }
  ) async {
    if(evaluatorIds.isEmpty) return;
    final conflicts=await tx.execute(Sql.named('''
      SELECT EXISTS(
        SELECT 1
        FROM unnest(CAST(@evaluator_ids AS uuid[])) AS requested(evaluator_id)
        JOIN hr.recruitment_interview_evaluator assigned
          ON assigned.company_id=CAST(@company AS uuid)
          AND assigned.evaluator_id=requested.evaluator_id
        JOIN hr.recruitment_interview other
          ON other.company_id=assigned.company_id
          AND other.interview_id=assigned.interview_id
        WHERE assigned.interview_id=CAST(@interview AS uuid)
          OR (assigned.interview_id<>CAST(@interview AS uuid)
            AND other.status='scheduled'
            AND other.starts_at<CAST(@ends AS timestamptz)
            AND other.ends_at>CAST(@starts AS timestamptz))
      )
    '''),parameters:{
      'evaluator_ids':evaluatorIds,'company':company,'interview':interview,
      'starts':startsAt,'ends':endsAt,
    });
    if(conflicts.isNotEmpty && conflicts.single[0]==true) {
      throw const OperationConflict();
    }
  }

  Future<void> _assertScheduledEvaluatorsAvailable(
    Session tx,{
    required String company,required String interview,
    required String startsAt,required String endsAt,
  }
  ) async {
    final conflicts=await tx.execute(Sql.named('''
      SELECT EXISTS(
        SELECT 1
        FROM hr.recruitment_interview_evaluator target
        JOIN hr.recruitment_interview_evaluator assigned
          ON assigned.company_id=target.company_id
          AND assigned.evaluator_id=target.evaluator_id
          AND assigned.interview_id<>target.interview_id
        JOIN hr.recruitment_interview other
          ON other.company_id=assigned.company_id
          AND other.interview_id=assigned.interview_id
        WHERE target.company_id=CAST(@company AS uuid)
          AND target.interview_id=CAST(@interview AS uuid)
          AND other.status='scheduled'
          AND other.starts_at<CAST(@ends AS timestamptz)
          AND other.ends_at>CAST(@starts AS timestamptz)
      )
    '''),parameters:{
      'company':company,'interview':interview,
      'starts':startsAt,'ends':endsAt,
    });
    if(conflicts.isNotEmpty && conflicts.single[0]==true) {
      throw const OperationConflict();
    }
  }

  Future<void> _interviewEvent(
    Session tx,{required String company,required String interview,
    required int version,required String type,required String actor,
    required String operation}
  ) async {
    await tx.execute(Sql.named('''
      INSERT INTO hr.recruitment_interview_event(
        company_id,interview_id,version,event_type,actor_id,operation_id)
      VALUES(CAST(@company AS uuid),CAST(@interview AS uuid),@version,@type,
        CAST(@actor AS uuid),CAST(@operation AS uuid))
    '''),parameters:{
      'company':company,'interview':interview,'version':version,
      'type':type,'actor':actor,'operation':operation,
    });
  }

  Future<void> _evaluationEvent(
    Session tx,{required String company,required String evaluation,
    required int version,required String type,required String actor,
    required String operation}
  ) async {
    await tx.execute(Sql.named('''
      INSERT INTO hr.recruitment_interview_evaluation_event(
        company_id,evaluation_id,version,event_type,actor_id,operation_id)
      VALUES(CAST(@company AS uuid),CAST(@evaluation AS uuid),@version,@type,
        CAST(@actor AS uuid),CAST(@operation AS uuid))
    '''),parameters:{
      'company':company,'evaluation':evaluation,'version':version,
      'type':type,'actor':actor,'operation':operation,
    });
  }

  Future<void> _setActor(Session tx,String actor) async {
    await tx.execute(Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters:{'actor':actor});
  }
}
