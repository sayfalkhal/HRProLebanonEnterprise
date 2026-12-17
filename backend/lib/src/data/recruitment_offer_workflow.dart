import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class RecruitmentOfferWorkflow {
  RecruitmentOfferWorkflow(this.pool)
    : operations=IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<bool> lifecycleEnabled() => pool.runTx((tx) async {
    final rows=await tx.execute(Sql.named(
      'SELECT hr.recruitment_offer_lifecycle_enabled()',
    ));
    return rows.isNotEmpty && rows.single[0]==true;
  });

  Future<Map<String,dynamic>> list({
    required String actor,
    required String company,
    required String request,
  }) => pool.runTx((tx) async {
    await _setActor(tx,actor);
    final access=await tx.execute(
      Sql.named('''
        SELECT hr.recruitment_request_has_access(
            CAST(@company AS uuid),CAST(@request AS uuid),
            'recruitment.request.read')
          AND (
            hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.offer.manage')
            OR hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.offer.approve'))
      '''),
      parameters:{'company':company,'request':request},
    );
    if(access.isEmpty || access.single[0]!=true) {
      throw const OperationDenied();
    }
    final rows=await tx.execute(
      Sql.named('''
        SELECT offer_id::text,request_id::text,invitation_id::text,
          reservation_id::text,seat_ordinal,salary_amount::text,
          salary_currency,pay_period,expected_start_date::text,expires_at::text,
          status,approved_by::text,approved_at::text,actual_start_date::text,
          employee_id::text,version,created_by::text,created_at::text,updated_at::text
        FROM hr.recruitment_offer
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid)
        ORDER BY created_at DESC,offer_id
      '''),
      parameters:{'company':company,'request':request},
    );
    final capabilityRows=await tx.execute(
      Sql.named('''
        WITH request_state AS (
          SELECT status='approved' AS is_approved
          FROM hr.recruitment_request
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@request AS uuid)
        )
        SELECT COALESCE((SELECT is_approved FROM request_state),false)
            AND hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.request.manage')
            AND hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.offer.manage') AS can_manage,
          COALESCE((SELECT is_approved FROM request_state),false)
            AND hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.request.manage')
            AND hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.offer.approve') AS can_approve,
          COALESCE((SELECT is_approved FROM request_state),false)
            AND hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.request.manage')
            AND hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.offer.manage') AS can_confirm_actual_start
      '''),
      parameters:{'company':company,'request':request},
    );
    if(capabilityRows.isEmpty) throw const OperationDenied();
    final canApprove = capabilityRows.single[1] == true;
    final items = rows.map((row) {
      final item = row.toColumnMap();
      final createdBy = item.remove('created_by');
      item['can_approve'] = canApprove &&
          item['status'] == 'pending_approval' && createdBy != actor;
      return item;
    }).toList();
    return {
      'items':items,
      'capabilities':capabilityRows.single.toColumnMap(),
    };
  });

  Future<Map<String,dynamic>> create({
    required String actor,
    required String company,
    required String request,
    required String invitation,
    required String salaryAmount,
    required String salaryCurrency,
    required String payPeriod,
    required String expectedStartDate,
    required String expiresAt,
    required String operation,
  }) => operations.apply(
    actor:actor,
    company:company,
    operation:operation,
    permission:'recruitment.offer.manage',
    scopePermissions:const [
      'recruitment.request.manage','recruitment.offer.manage',
    ],
    canonicalInput:jsonEncode([
      'recruitment_offer.create',request,invitation,salaryAmount,
      salaryCurrency,payPeriod,expectedStartDate,expiresAt,
    ]),
    resolveScopeBranches:(tx)=>_requestBranches(tx,company,request),
    mutate:(tx) async {
      await _lockApprovedRequest(tx,company,request);
      final rows=await tx.execute(
        Sql.named('''
          INSERT INTO hr.recruitment_offer(
            company_id,request_id,invitation_id,reservation_id,seat_ordinal,
            salary_amount,salary_currency,pay_period,expected_start_date,
            expires_at,status,version,last_change_kind,created_by,
            last_changed_by,created_operation,last_operation)
          SELECT CAST(@company AS uuid),i.request_id,i.invitation_id,
            i.reservation_id,i.seat_ordinal,CAST(@amount AS numeric),@currency,
            @period,CAST(@start AS date),CAST(@expires AS timestamptz),
            'draft',1,'draft_created',CAST(@actor AS uuid),
            CAST(@actor AS uuid),CAST(@operation AS uuid),CAST(@operation AS uuid)
          FROM hr.recruitment_candidate_invitation i
          WHERE i.company_id=CAST(@company AS uuid)
            AND i.request_id=CAST(@request AS uuid)
            AND i.invitation_id=CAST(@invitation AS uuid)
            AND i.status='consumed'
          RETURNING offer_id::text,request_id::text,invitation_id::text,
            reservation_id::text,seat_ordinal,salary_amount::text,
            salary_currency,pay_period,expected_start_date::text,
            expires_at::text,status,version,created_by::text,created_at::text
        '''),
        parameters:{
          'company':company,'request':request,'invitation':invitation,
          'amount':salaryAmount,'currency':salaryCurrency,'period':payPeriod,
          'start':expectedStartDate,'expires':expiresAt,'actor':actor,
          'operation':operation,
        },
      );
      if(rows.isEmpty) throw const OperationDenied();
      final offer=rows.single.toColumnMap();
      await _event(tx,company:company,offer:offer['offer_id'] as String,
        version:1,type:'draft_created',actor:actor,operation:operation);
      return offer;
    },
  );

  Future<Map<String,dynamic>> updateDraft({
    required String actor,
    required String company,
    required String request,
    required String offer,
    required int version,
    required String salaryAmount,
    required String salaryCurrency,
    required String payPeriod,
    required String expectedStartDate,
    required String expiresAt,
    required String operation,
  }) => operations.apply(
    actor:actor,company:company,operation:operation,
    permission:'recruitment.offer.manage',
    scopePermissions:const [
      'recruitment.request.manage','recruitment.offer.manage',
    ],
    canonicalInput:jsonEncode([
      'recruitment_offer.update_draft',request,offer,version,salaryAmount,
      salaryCurrency,payPeriod,expectedStartDate,expiresAt,
    ]),
    resolveScopeBranches:(tx)=>_requestBranches(tx,company,request),
    mutate:(tx) async {
      await _lockApprovedRequest(tx,company,request);
      final current=await tx.execute(
        Sql.named('''
          SELECT status,version FROM hr.recruitment_offer
          WHERE company_id=CAST(@company AS uuid)
            AND request_id=CAST(@request AS uuid)
            AND offer_id=CAST(@offer AS uuid)
          FOR UPDATE
        '''),
        parameters:{'company':company,'request':request,'offer':offer},
      );
      if(current.isEmpty) throw const OperationDenied();
      if(!{'draft','approved'}.contains(current.single[0]) ||
          current.single[1]!=version || version>=2147483647) {
        throw const OperationConflict();
      }
      final rows=await tx.execute(
        Sql.named('''
          UPDATE hr.recruitment_offer
          SET salary_amount=CAST(@amount AS numeric),salary_currency=@currency,
            pay_period=@period,expected_start_date=CAST(@start AS date),
            expires_at=CAST(@expires AS timestamptz),
            status=CASE WHEN status='approved' THEN 'pending_approval' ELSE status END,
            approved_by=CASE WHEN status='approved' THEN NULL ELSE approved_by END,
            approved_at=CASE WHEN status='approved' THEN NULL ELSE approved_at END,
            version=version+1,
            last_change_kind=CASE WHEN status='approved'
              THEN 'approval_reset' ELSE 'draft_updated' END,
            last_changed_by=CAST(@actor AS uuid),
            last_operation=CAST(@operation AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND request_id=CAST(@request AS uuid)
            AND offer_id=CAST(@offer AS uuid)
            AND status IN ('draft','approved') AND version=@version
            AND version<2147483647
          RETURNING offer_id::text,request_id::text,invitation_id::text,
            reservation_id::text,seat_ordinal,salary_amount::text,
            salary_currency,pay_period,expected_start_date::text,
            expires_at::text,status,last_change_kind,version,
            created_by::text,created_at::text
        '''),
        parameters:{
          'amount':salaryAmount,'currency':salaryCurrency,'period':payPeriod,
          'start':expectedStartDate,'expires':expiresAt,'actor':actor,
          'operation':operation,'company':company,'request':request,
          'offer':offer,'version':version,
        },
      );
      if(rows.isEmpty) throw const OperationConflict();
      final result=rows.single.toColumnMap();
      await _event(tx,company:company,offer:offer,
        version:result['version'] as int,
        type:result['last_change_kind'] as String,
        actor:actor,operation:operation);
      return result;
    },
  );

  Future<Map<String,dynamic>> submit({
    required String actor,required String company,required String request,
    required String offer,required int version,required String operation,
  }) => _transition(
    actor:actor,company:company,request:request,offer:offer,version:version,
    operation:operation,permission:'recruitment.offer.manage',
    event:'submitted_for_approval',from:'draft',to:'pending_approval',
  );

  Future<Map<String,dynamic>> approve({
    required String actor,required String company,required String request,
    required String offer,required int version,required String operation,
  }) => _transition(
    actor:actor,company:company,request:request,offer:offer,version:version,
    operation:operation,permission:'recruitment.offer.approve',
    event:'approved',from:'pending_approval',to:'approved',
  );

  Future<Map<String,dynamic>> sendOffer({
    required String actor,required String company,required String request,
    required String offer,required int version,required String operation,
  }) => _transition(
    actor:actor,company:company,request:request,offer:offer,version:version,
    operation:operation,permission:'recruitment.offer.manage',
    event:'offer_sent',from:'approved',to:'sent',
  );

  Future<Map<String,dynamic>> acceptOffer({
    required String actor,required String company,required String request,
    required String offer,required int version,required String operation,
  }) {
    // A staff session is not proof that the caller is the offer recipient.
    // Keep this data-layer entry point deny-only until an approved recipient
    // identity contract is available.
    throw const OperationDenied();
  }

  Future<Map<String,dynamic>> rejectOffer({
    required String actor,required String company,required String request,
    required String offer,required int version,required String operation,
  }) {
    // A staff session is not proof that the caller is the offer recipient.
    // Keep this data-layer entry point deny-only until an approved recipient
    // identity contract is available.
    throw const OperationDenied();
  }

  Future<Map<String,dynamic>> expireOffer({
    required String actor,required String company,required String request,
    required String offer,required int version,required String operation,
  }) => _transition(
    actor:actor,company:company,request:request,offer:offer,version:version,
    operation:operation,permission:'recruitment.offer.manage',
    event:'offer_expired',from:'sent',to:'expired',
  );

  Future<Map<String,dynamic>> _transition({
    required String actor,required String company,required String request,
    required String offer,required int version,required String operation,
    required String permission,required String event,required String from,
    required String to,
  }) => operations.apply(
    actor:actor,company:company,operation:operation,permission:permission,
    scopePermissions:['recruitment.request.manage',permission],
    canonicalInput:jsonEncode([
      'recruitment_offer.$event',request,offer,version,
    ]),
    resolveScopeBranches:(tx)=>_requestBranches(tx,company,request),
    mutate:(tx) async {
      await _lockApprovedRequest(tx,company,request);
      final current=await tx.execute(
        Sql.named('''
          SELECT status,version,created_by::text FROM hr.recruitment_offer
          WHERE company_id=CAST(@company AS uuid)
            AND request_id=CAST(@request AS uuid)
            AND offer_id=CAST(@offer AS uuid)
          FOR UPDATE
        '''),
        parameters:{'company':company,'request':request,'offer':offer},
      );
      if(current.isEmpty) throw const OperationDenied();
      if(current.single[0]!=from || current.single[1]!=version ||
          version>=2147483647) {
        throw const OperationConflict();
      }
      if(to=='approved' && current.single[2]==actor) {
        throw const OperationDenied();
      }
      final rows=await tx.execute(
        Sql.named('''
          UPDATE hr.recruitment_offer
          SET status=@to,
            approved_by=CASE WHEN @to='approved' THEN CAST(@actor AS uuid)
              ELSE approved_by END,
            approved_at=CASE WHEN @to='approved' THEN now()
              ELSE approved_at END,
            version=version+1,last_change_kind=@event,
            last_changed_by=CAST(@actor AS uuid),
            last_operation=CAST(@operation AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND request_id=CAST(@request AS uuid)
            AND offer_id=CAST(@offer AS uuid)
            AND status=@from AND version=@version
            AND version<2147483647
          RETURNING offer_id::text,request_id::text,status,approved_by::text,
            approved_at::text,version,updated_at::text
        '''),
        parameters:{
          'to':to,'actor':actor,'event':event,'operation':operation,
          'company':company,'request':request,'offer':offer,'from':from,
          'version':version,
        },
      );
      if(rows.isEmpty) throw const OperationConflict();
      final result=rows.single.toColumnMap();
      await _event(tx,company:company,offer:offer,
        version:result['version'] as int,type:event,
        actor:actor,operation:operation);
      return result;
    },
  );

  Future<void> _lockApprovedRequest(
    Session tx,String company,String request,
  ) async {
    final rows=await tx.execute(
      Sql.named('''
        SELECT status FROM hr.recruitment_request
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@request AS uuid)
        FOR UPDATE
      '''),
      parameters:{'company':company,'request':request},
    );
    if(rows.isEmpty || rows.single[0]!='approved') {
      throw const OperationDenied();
    }
  }

  Future<List<String>?> _requestBranches(
    Session tx,String company,String request,
  ) async {
    final rows=await tx.execute(
      Sql.named('''
        SELECT branch_id::text
        FROM hr.recruitment_request_branch_scope(
          CAST(@company AS uuid),CAST(@request AS uuid),
          'recruitment.request.manage')
      '''),
      parameters:{'company':company,'request':request},
    );
    if(rows.isEmpty) throw const OperationDenied();
    final branch=rows.single[0] as String?;
    return branch==null ? null : [branch];
  }

  Future<void> _event(
    Session tx,{required String company,required String offer,
    required int version,required String type,required String actor,
    required String operation}
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.recruitment_offer_event(
          company_id,offer_id,version,event_type,actor_id,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@offer AS uuid),@version,@type,
          CAST(@actor AS uuid),CAST(@operation AS uuid))
      '''),
      parameters:{
        'company':company,'offer':offer,'version':version,'type':type,
        'actor':actor,'operation':operation,
      },
    );
  }

  Future<void> _setActor(Session tx,String actor) async {
    await tx.execute(Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters:{'actor':actor});
  }
}
