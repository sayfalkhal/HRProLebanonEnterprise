import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';
import 'expense_claims.dart';

final class ExpenseClaimWorkflow {
  ExpenseClaimWorkflow(this.claims)
    : pool = claims.pool,
      cipher = claims.cipher,
      operations = IdempotentOperations(claims.pool);

  final ExpenseClaims claims;
  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> categories({
    required String actor, required String company, required String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final capabilities=await _choiceCapabilities(tx,company,branch);
    if(capabilities['can_configure']!=true && capabilities['can_read_choices']!=true) {
      throw const OperationDenied();
    }
    final rows = await tx.execute(Sql.named('''
      SELECT id::text,branch_id::text,code,label_ar,label_en,label_fr,active,version
      FROM hr.expense_claim_category WHERE company_id=CAST(@company AS uuid)
        AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
        AND (active OR @includeInactive)
      ORDER BY lower(code),id
    '''), parameters: {'company': company, 'branch': branch,
      'includeInactive':capabilities['can_configure']});
    return {'categories': [for (final r in rows) capabilities['can_configure']==true ? {
      'id':r[0],'branch_id':r[1],'code':r[2],'label_ar':r[3],
      'label_en':r[4],'label_fr':r[5],'active':r[6],'version':r[7],
    } : {
      'id':r[0],'code':r[2],'label_ar':r[3],'label_en':r[4],'label_fr':r[5],
    }], 'capabilities': capabilities};
  });

  Future<Map<String, dynamic>> selfChoices({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final scope = await _lockIdentityScope(tx, company);
    final employee = scope['employee_id'] as String;
    final branch = scope['branch_id'] as String?;
    final capabilities = await _choiceCapabilities(tx, company, branch);
    if (capabilities['can_read_choices'] != true) throw const OperationDenied();
    final categoryRows = await tx.execute(Sql.named('''
      SELECT id::text,code,label_ar,label_en,label_fr
      FROM hr.expense_claim_category
      WHERE company_id=CAST(@company AS uuid)
        AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND active
      ORDER BY lower(code),id
    '''), parameters: {'company': company, 'branch': branch});
    final currencyRows = await tx.execute(Sql.named('''
      SELECT currency FROM hr.expense_claim_currency
      WHERE company_id=CAST(@company AS uuid)
        AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND active
      ORDER BY currency
    '''), parameters: {'company': company, 'branch': branch});
    return {
      'categories': [for (final row in categoryRows) {
        'id': row[0], 'code': row[1], 'label_ar': row[2],
        'label_en': row[3], 'label_fr': row[4],
      }],
      'currencies': [for (final row in currencyRows) row[0]],
      'capabilities': {'can_read_choices': true},
    };
  });

  Future<Map<String, dynamic>> currencies({
    required String actor, required String company, required String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final capabilities=await _choiceCapabilities(tx,company,branch);
    if(capabilities['can_configure']!=true && capabilities['can_read_choices']!=true) {
      throw const OperationDenied();
    }
    final rows = await tx.execute(Sql.named('''
      SELECT branch_id::text,currency,active,version FROM hr.expense_claim_currency
      WHERE company_id=CAST(@company AS uuid)
        AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
        AND (active OR @includeInactive)
      ORDER BY currency
    '''), parameters: {'company': company, 'branch': branch,
      'includeInactive':capabilities['can_configure']});
    return {'currencies': [for (final r in rows) capabilities['can_configure']==true ? {
      'branch_id':r[0],'currency':r[1],'active':r[2],'version':r[3],
    } : r[1]], 'capabilities': capabilities};
  });

  Future<Map<String, dynamic>> reviewPolicy({
    required String actor, required String company, required String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireConfig(tx, company, branch);
    final rows = await tx.execute(Sql.named('''
      SELECT id::text,branch_id::text,reviewer_user_ids::text,active,version
      FROM hr.expense_claim_review_policy WHERE company_id=CAST(@company AS uuid)
        AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND active
    '''), parameters: {'company': company, 'branch': branch});
    final row = rows.isEmpty ? null : rows.single;
    return {'policy': row == null ? null : {
      'id':row[0],'branch_id':row[1],
      'reviewer_user_ids':_uuidArray(row[2] as String),
      'active':row[3],'version':row[4],
    }, 'capabilities': {'can_configure': true}};
  });

  Future<Map<String, dynamic>> createCategory({
    required String actor,required String company,required String operation,
    required String? branch,required String code,required String ar,
    required String en,required String fr,required bool active,
  }) => operations.apply(actor:actor,company:company,operation:operation,
    permission:'expense.claim.configure',scopePermissions:const ['expense.claim.configure'],
    scopeBranches:branch == null ? null : [branch],
    canonicalInput:jsonEncode(['expense.category.create',branch,code,ar,en,fr,active]),
    mutate:(tx) async {
      await _actor(tx,actor);
      final rows=await tx.execute(Sql.named('''
        INSERT INTO hr.expense_claim_category(company_id,branch_id,code,label_ar,label_en,label_fr,
          active,version,created_by,updated_by)
        VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),@code,@ar,@en,@fr,@active,1,
          CAST(@actor AS uuid),CAST(@actor AS uuid))
        RETURNING id::text,active,version
      '''),parameters:{'company':company,'branch':branch,'code':code,'ar':ar,'en':en,'fr':fr,
        'active':active,'actor':actor});
      final id=rows.single[0] as String;
      await _configEvent(tx,company:company,branch:branch,type:'category',id:id,version:1,
        event:'created',actor:actor,snapshot:{'code':code,'label_ar':ar,'label_en':en,'label_fr':fr,'active':active});
      return {'category':{'id':id,'active':active,'version':1}};
    });

  Future<Map<String, dynamic>> updateCategory({
    required String actor,required String company,required String operation,
    required String id,required int version,required String? branch,
    required String code,required String ar,required String en,required String fr,
    required bool active,
  }) => operations.apply(actor:actor,company:company,operation:operation,
    permission:'expense.claim.configure',scopePermissions:const ['expense.claim.configure'],
    scopeBranches:branch == null ? null : [branch],
    canonicalInput:jsonEncode(['expense.category.update',id,version,branch,code,ar,en,fr,active]),
    mutate:(tx) async {
      await _actor(tx,actor);
      final rows=await tx.execute(Sql.named('''
        UPDATE hr.expense_claim_category SET code=@code,label_ar=@ar,label_en=@en,label_fr=@fr,
          active=@active,version=version+1,updated_by=CAST(@actor AS uuid),updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND version=@version
        RETURNING active,version
      '''),parameters:{'company':company,'id':id,'branch':branch,'code':code,'ar':ar,'en':en,
        'fr':fr,'active':active,'actor':actor,'version':version});
      if(rows.isEmpty) throw const OperationConflict();
      final next=rows.single[1] as int;
      await _configEvent(tx,company:company,branch:branch,type:'category',id:id,version:next,
        event:'updated',actor:actor,snapshot:{'code':code,'label_ar':ar,'label_en':en,'label_fr':fr,'active':active});
      return {'category':{'id':id,'active':active,'version':next}};
    });

  Future<Map<String, dynamic>> createCurrency({
    required String actor,required String company,required String operation,
    required String? branch,required String currency,required bool active,
  }) => operations.apply(actor:actor,company:company,operation:operation,
    permission:'expense.claim.configure',scopePermissions:const ['expense.claim.configure'],
    scopeBranches:branch == null ? null : [branch],
    canonicalInput:jsonEncode(['expense.currency.create',branch,currency,active]),
    mutate:(tx) async {
      await _actor(tx,actor);
      final rows=await tx.execute(Sql.named('''
        INSERT INTO hr.expense_claim_currency(company_id,branch_id,currency,active,version,created_by,updated_by)
        VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),@currency,@active,1,CAST(@actor AS uuid),CAST(@actor AS uuid))
        RETURNING id::text,version
      '''),parameters:{'company':company,'branch':branch,'currency':currency,'active':active,'actor':actor});
      await _configEvent(tx,company:company,branch:branch,type:'currency',id:rows.single[0] as String,version:1,
        event:'created',actor:actor,snapshot:{'currency':currency,'active':active});
      return {'currency':{'branch_id':branch,'active':active,'version':rows.single[1]}};
    });

  Future<Map<String, dynamic>> updateCurrency({
    required String actor,required String company,required String operation,
    required String? branch,required String currency,required int version,required bool active,
  }) => operations.apply(actor:actor,company:company,operation:operation,
    permission:'expense.claim.configure',scopePermissions:const ['expense.claim.configure'],
    scopeBranches:branch == null ? null : [branch],
    canonicalInput:jsonEncode(['expense.currency.update',branch,currency,version,active]),
    mutate:(tx) async {
      await _actor(tx,actor);
      final rows=await tx.execute(Sql.named('''
        UPDATE hr.expense_claim_currency SET active=@active,version=version+1,
          updated_by=CAST(@actor AS uuid),updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND currency=@currency
          AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND version=@version
        RETURNING id::text,version
      '''),parameters:{'company':company,'branch':branch,'currency':currency,'version':version,'active':active,'actor':actor});
      if(rows.isEmpty) throw const OperationConflict();
      final next=rows.single[1] as int;
      await _configEvent(tx,company:company,branch:branch,type:'currency',id:rows.single[0] as String,version:next,
        event:'updated',actor:actor,snapshot:{'currency':currency,'active':active});
      return {'currency':{'branch_id':branch,'active':active,'version':next}};
    });

  Future<Map<String, dynamic>> createReviewPolicy({
    required String actor,required String company,required String operation,
    required String? branch,required List<String> reviewers,required bool active,
  }) => operations.apply(actor:actor,company:company,operation:operation,
    permission:'expense.claim.configure',scopePermissions:const ['expense.claim.configure'],
    scopeBranches:branch == null ? null : [branch],
    canonicalInput:jsonEncode(['expense.policy.create',branch,reviewers,active]),
    mutate:(tx) async {
      await _actor(tx,actor);
      final rows=await tx.execute(Sql.named('''
        INSERT INTO hr.expense_claim_review_policy(company_id,branch_id,reviewer_user_ids,
          active,version,created_by,updated_by)
        VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@reviewers AS uuid[]),
          @active,1,CAST(@actor AS uuid),CAST(@actor AS uuid))
        RETURNING id::text,version
      '''),parameters:{'company':company,'branch':branch,'reviewers':reviewers,'active':active,'actor':actor});
      final id=rows.single[0] as String;
      await _configEvent(tx,company:company,branch:branch,type:'review_policy',id:id,version:1,
        event:'created',actor:actor,snapshot:{'reviewer_user_ids':reviewers,'active':active});
      return {'policy':{'id':id,'branch_id':branch,'active':active,'version':1}};
    });

  Future<Map<String, dynamic>> updateReviewPolicy({
    required String actor,required String company,required String operation,
    required String id,required int version,required String? branch,
    required List<String> reviewers,required bool active,
  }) => operations.apply(actor:actor,company:company,operation:operation,
    permission:'expense.claim.configure',scopePermissions:const ['expense.claim.configure'],
    scopeBranches:branch == null ? null : [branch],
    canonicalInput:jsonEncode(['expense.policy.update',id,branch,version,reviewers,active]),
    mutate:(tx) async {
      await _actor(tx,actor);
      final rows=await tx.execute(Sql.named('''
        UPDATE hr.expense_claim_review_policy SET reviewer_user_ids=CAST(@reviewers AS uuid[]),
          active=@active,version=version+1,updated_by=CAST(@actor AS uuid),updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND version=@version
        RETURNING version
      '''),parameters:{'company':company,'id':id,'branch':branch,'version':version,
        'reviewers':reviewers,'active':active,'actor':actor});
      if(rows.isEmpty) throw const OperationConflict();
      final next=rows.single[0] as int;
      await _configEvent(tx,company:company,branch:branch,type:'review_policy',id:id,version:next,
        event:'updated',actor:actor,snapshot:{'reviewer_user_ids':reviewers,'active':active});
      return {'policy':{'id':id,'branch_id':branch,'active':active,'version':next}};
    });

  Future<Map<String,dynamic>> submit({
    required String actor,required String company,required String employee,
    required String claim,required int version,required String operation,
    bool selfService = false,
  }) => _claimMutation(actor:actor,company:company,employee:employee,claim:claim,
    version:version,operation:operation,permission:'expense.claim.submit',
    selfService:selfService,
    canonical:['expense.claim.submit',employee,claim,version],mutate:(tx,row) async {
      if(row['status']!='draft' || row['version']!=version) throw const OperationConflict();
      final cycle=(row['current_cycle'] as int)+1;
      await _openCycle(tx,company:company,employee:employee,claim:claim,
        revision:row['current_revision'] as int,cycle:cycle,
        branch:row['branch_id_at_submission'] as String?);
      final next=version+1;
      await tx.execute(Sql.named('''
        UPDATE hr.expense_claim SET status='submitted',current_cycle=@cycle,
          version=@version,updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND id=CAST(@claim AS uuid)
      '''),parameters:{'company':company,'employee':employee,'claim':claim,'cycle':cycle,'version':next});
      await _event(tx,actor:actor,company:company,employee:employee,claim:claim,
        version:next,event:'submitted',operation:operation);
      await _audit(tx,actor:actor,company:company,claim:claim,event:'submitted',
        version:next,revision:row['current_revision'] as int,cycle:cycle);
      return {'id':claim,'status':'submitted','version':next,'revision':row['current_revision']};
    });

  Future<Map<String,dynamic>> resubmit({
    required String actor,required String company,required String employee,
    required String claim,required int version,required String operation,
    bool selfService = false,
  }) => _claimMutation(actor:actor,company:company,employee:employee,claim:claim,
    version:version,operation:operation,permission:'expense.claim.submit',
    selfService:selfService,
    canonical:['expense.claim.resubmit',employee,claim,version],mutate:(tx,row) async {
      if(row['status']!='rejected' || row['version']!=version) throw const OperationConflict();
      final cycle=(row['current_cycle'] as int)+1;
      await _openCycle(tx,company:company,employee:employee,claim:claim,
        revision:row['current_revision'] as int,cycle:cycle,
        branch:row['branch_id_at_submission'] as String?);
      final next=version+1;
      await tx.execute(Sql.named('''
        UPDATE hr.expense_claim SET status='submitted',current_cycle=@cycle,
          version=@version,updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND id=CAST(@claim AS uuid)
      '''),parameters:{'company':company,'employee':employee,'claim':claim,'cycle':cycle,'version':next});
      await _event(tx,actor:actor,company:company,employee:employee,claim:claim,
        version:next,event:'resubmitted',operation:operation);
      await _audit(tx,actor:actor,company:company,claim:claim,event:'resubmitted',
        version:next,revision:row['current_revision'] as int,cycle:cycle);
      return {'id':claim,'status':'submitted','version':next,'revision':row['current_revision']};
    });

  Future<Map<String,dynamic>> review({
    required String actor,required String company,required String employee,
    required String claim,required int version,required String operation,
    required String decision,required String? reason,
  }) => _claimMutation(actor:actor,company:company,employee:employee,claim:claim,
    version:version,operation:operation,permission:'expense.claim.review',
    canonical:['expense.claim.review',employee,claim,version,decision,reason],mutate:(tx,row) async {
      if(row['status']!='submitted' || row['version']!=version) throw const OperationConflict();
      final cycle=row['current_cycle'] as int;
      final nextRows=await tx.execute(Sql.named('''
        SELECT s.step_number,s.reviewer_user_id::text FROM hr.expense_claim_review_step s
        WHERE s.company_id=CAST(@company AS uuid) AND s.claim_id=CAST(@claim AS uuid)
          AND s.cycle=@cycle AND NOT EXISTS (SELECT 1 FROM hr.expense_claim_review_decision d
            WHERE d.company_id=s.company_id AND d.claim_id=s.claim_id AND d.cycle=s.cycle
              AND d.step_number=s.step_number)
        ORDER BY s.step_number LIMIT 1
      '''),parameters:{'company':company,'claim':claim,'cycle':cycle});
      if(nextRows.isEmpty || nextRows.single[1]!=actor) throw const OperationDenied();
      final step=nextRows.single[0] as int;
      await tx.execute(Sql.named('''
        INSERT INTO hr.expense_claim_review_decision(company_id,employee_id,claim_id,cycle,
          step_number,decision,reason,actor_id,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@claim AS uuid),@cycle,
          @step,@decision,@reason,CAST(@actor AS uuid),CAST(@operation AS uuid))
      '''),parameters:{'company':company,'employee':employee,'claim':claim,'cycle':cycle,
        'step':step,'decision':decision,'reason':reason,'actor':actor,'operation':operation});
      final nextPending=await tx.execute(Sql.named('''
        SELECT EXISTS(SELECT 1 FROM hr.expense_claim_review_step s
          WHERE s.company_id=CAST(@company AS uuid) AND s.claim_id=CAST(@claim AS uuid)
            AND s.cycle=@cycle AND NOT EXISTS(SELECT 1 FROM hr.expense_claim_review_decision d
              WHERE d.company_id=s.company_id AND d.claim_id=s.claim_id AND d.cycle=s.cycle
                AND d.step_number=s.step_number))
      '''),parameters:{'company':company,'claim':claim,'cycle':cycle});
      final status=decision=='reject'?'rejected':(nextPending.single[0]==true?'submitted':'approved');
      if(status!='submitted') {
        await tx.execute(Sql.named('''
          UPDATE hr.expense_claim_review_cycle SET status=@status
          WHERE company_id=CAST(@company AS uuid) AND claim_id=CAST(@claim AS uuid)
            AND cycle=@cycle AND status='pending'
        '''),parameters:{'company':company,'claim':claim,'cycle':cycle,'status':status});
      }
      final nextVersion=version+1;
      await tx.execute(Sql.named('''
        UPDATE hr.expense_claim SET status=@status,version=@version,updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND id=CAST(@claim AS uuid)
      '''),parameters:{'company':company,'employee':employee,'claim':claim,
        'status':status,'version':nextVersion});
      final event=decision=='reject'?'rejected':(status=='approved'?'approved':'review_approved');
      await _event(tx,actor:actor,company:company,employee:employee,claim:claim,
        version:nextVersion,event:event,operation:operation);
      await _audit(tx,actor:actor,company:company,claim:claim,event:event,
        version:nextVersion,revision:row['current_revision'] as int,cycle:cycle);
      return {'id':claim,'status':status,'version':nextVersion,'revision':row['current_revision']};
    });

  Future<Map<String,dynamic>> correct({
    required String actor,required String company,required String employee,
    required String claim,required int version,required String operation,
    required String incurredOn,required String amount,required String currency,
    required String? categoryId,required String? projectReference,
    required String? costCenterId,required String purpose,
    bool selfService = false,
  }) => _claimMutation(actor:actor,company:company,employee:employee,claim:claim,
    version:version,operation:operation,permission:'expense.claim.submit',
    selfService:selfService,
    canonical:['expense.claim.correct',employee,claim,version,incurredOn,amount,currency,
      categoryId,projectReference,costCenterId,cipher.fingerprint(purpose)],mutate:(tx,row) async {
      if(!{'approved','rejected'}.contains(row['status']) || row['version']!=version) {
        throw const OperationConflict();
      }
      final encrypted=await cipher.encrypt({'purpose':purpose},company:company,employee:employee);
      final revision=(row['current_revision'] as int)+1;
      final nextVersion=version+1;
      await tx.execute(Sql.named('''
        INSERT INTO hr.expense_claim_revision(company_id,employee_id,claim_id,revision,
          incurred_on,amount,currency,category_id,project_reference,cost_center_id,
          purpose_ciphertext,created_by,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@claim AS uuid),@revision,
          CAST(@date AS date),CAST(@amount AS numeric),@currency,CAST(@category AS uuid),
          @project,CAST(@cost AS uuid),@purpose,CAST(@actor AS uuid),CAST(@operation AS uuid))
      '''),parameters:{'company':company,'employee':employee,'claim':claim,'revision':revision,
        'date':incurredOn,'amount':amount,'currency':currency,'category':categoryId,
        'project':projectReference,'cost':costCenterId,'purpose':encrypted,'actor':actor,'operation':operation});
      await tx.execute(Sql.named('''
        UPDATE hr.expense_claim SET status='draft',current_revision=@revision,version=@version,updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND id=CAST(@claim AS uuid)
      '''),parameters:{'company':company,'employee':employee,'claim':claim,
        'revision':revision,'version':nextVersion});
      await _event(tx,actor:actor,company:company,employee:employee,claim:claim,
        version:nextVersion,event:'corrected',operation:operation);
      await _audit(tx,actor:actor,company:company,claim:claim,event:'corrected',
        version:nextVersion,revision:revision,cycle:row['current_cycle'] as int);
      return {'id':claim,'status':'draft','version':nextVersion,'revision':revision};
    });

  Future<void> _openCycle(Session tx,{
    required String company,required String employee,
    required String claim,required int revision,required int cycle,
    required String? branch,
  }) async {
    final opened=await tx.execute(Sql.named('''
      SELECT hr.open_expense_claim_review_cycle(
        CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@claim AS uuid),
        @revision,@cycle,CAST(@branch AS uuid))
    '''),parameters:{'company':company,'employee':employee,'claim':claim,
      'revision':revision,'cycle':cycle,'branch':branch});
    if(opened.isEmpty) throw const OperationConflict();
  }

  Future<Map<String,dynamic>> _claimMutation({
    required String actor,required String company,required String employee,
    required String claim,required int version,required String operation,
    required String permission,required List<dynamic> canonical,
    bool selfService = false,
    required Future<Map<String,dynamic>> Function(Session,Map<String,dynamic>) mutate,
  }) => operations.apply(actor:actor,company:company,operation:operation,
    permission:permission,scopeEmployee:selfService ? null : employee,
    scopePermissions:[permission,'employee.read_sensitive'],requireActiveBranches:true,
    resolveScopeBranches:selfService
      ? (tx) => _resolveSelfScope(tx,company,employee) : null,
    canonicalInput:jsonEncode(canonical),mutate:(tx) async {
      await _actor(tx,actor);
      if(selfService) await _lockIdentityScope(tx,company,employee);
      final rows=await tx.execute(Sql.named('''
        SELECT c.id::text,c.status,c.version,c.current_revision,c.current_cycle,
          c.branch_id_at_submission::text,c.submitted_by::text
        FROM hr.expense_claim c WHERE c.company_id=CAST(@company AS uuid)
          AND c.employee_id=CAST(@employee AS uuid) AND c.id=CAST(@claim AS uuid) FOR UPDATE
      '''),parameters:{'company':company,'employee':employee,'claim':claim});
      if(rows.isEmpty) throw const ExpenseClaimNotFound();
      final row={'id':rows.single[0],'status':rows.single[1],'version':rows.single[2],
        'current_revision':rows.single[3],'current_cycle':rows.single[4],
        'branch_id_at_submission':rows.single[5],'submitted_by':rows.single[6]};
      if(row['version']!=version) throw const OperationConflict();
      return mutate(tx,row);
    });

  Future<Map<String,dynamic>> queue({
    required String actor,required String company,required String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx,actor);
    final allowed=await tx.execute(Sql.named('''
      SELECT (CASE WHEN CAST(@branch AS uuid) IS NULL THEN hr.can_access(CAST(@company AS uuid),'expense.claim.review')
        ELSE hr.can_access(CAST(@company AS uuid),'expense.claim.review')
          OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'expense.claim.review') END)
        AND (CASE WHEN CAST(@branch AS uuid) IS NULL THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
          ELSE hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
            OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'employee.read_sensitive') END)
    '''),parameters:{'company':company,'branch':branch});
    if(allowed.single[0]!=true) throw const OperationDenied();
    final rows=await tx.execute(Sql.named('''
      SELECT c.id::text,c.employee_id::text,c.branch_id_at_submission::text,c.status,
        r.incurred_on::text,r.amount::text,r.currency,r.category_id::text,r.purpose_ciphertext,
        c.version,c.current_revision,c.current_cycle,s.step_number,
        (SELECT count(*) FROM hr.expense_claim_review_step all_steps
          WHERE all_steps.company_id=s.company_id AND all_steps.claim_id=s.claim_id
            AND all_steps.cycle=s.cycle)
      FROM hr.expense_claim c JOIN hr.expense_claim_review_cycle cycle
        ON cycle.company_id=c.company_id AND cycle.claim_id=c.id AND cycle.cycle=c.current_cycle
      JOIN hr.expense_claim_review_step s ON s.company_id=cycle.company_id
        AND s.claim_id=cycle.claim_id AND s.cycle=cycle.cycle AND s.reviewer_user_id=hr.actor_id()
      JOIN hr.expense_claim_revision r ON r.company_id=c.company_id AND r.claim_id=c.id
        AND r.revision=c.current_revision
      WHERE c.company_id=CAST(@company AS uuid) AND c.status='submitted'
        AND c.branch_id_at_submission IS NOT DISTINCT FROM CAST(@branch AS uuid)
        AND hr.expense_claim_workflow_employee_access(c.company_id,c.employee_id,'expense.claim.review')
        AND NOT EXISTS(SELECT 1 FROM hr.expense_claim_review_decision d
          WHERE d.company_id=s.company_id AND d.claim_id=s.claim_id AND d.cycle=s.cycle
            AND d.step_number=s.step_number)
        AND NOT EXISTS(SELECT 1 FROM hr.expense_claim_review_step prior
          WHERE prior.company_id=s.company_id AND prior.claim_id=s.claim_id AND prior.cycle=s.cycle
            AND prior.step_number<s.step_number AND NOT EXISTS(
              SELECT 1 FROM hr.expense_claim_review_decision d
              WHERE d.company_id=prior.company_id AND d.claim_id=prior.claim_id
                AND d.cycle=prior.cycle AND d.step_number=prior.step_number))
      ORDER BY c.created_at,c.id
    '''),parameters:{'company':company,'branch':branch});
    final items=<Map<String,dynamic>>[];
    for(final r in rows) {
      final decoded=await cipher.decrypt(r[8] as List<int>,company:company,employee:r[1] as String);
      items.add({'claim_id':r[0],'employee_id':r[1],'branch_id_at_submission':r[2],
        'status':r[3],'incurred_on':r[4],'amount':r[5],'currency':r[6],
        'category_id':r[7],'purpose':decoded['purpose'],'version':r[9],
        'revision':r[10],'cycle':r[11],'current_step':r[12],'step_count':r[13]});
    }
    return {'claims':items,'capabilities':{'can_review':true}};
  });

  Future<Map<String,dynamic>> reviewHistory({
    required String actor,required String company,required String employee,required String claim,
    bool selfService = false,
  }) => pool.runTx((tx) async {
    await _actor(tx,actor);
    if(selfService) await _lockIdentityScope(tx,company,employee);
    if(selfService) await _requireDetailEmployeeAccess(tx,company,employee);
    final cycles=await tx.execute(Sql.named('''
      SELECT cycle,revision,policy_id::text,policy_version,submitted_by::text,status,
        limit_policy_id::text,limit_policy_version,limit_kind,limit_amount::text,
        limit_match_kind,limit_job_title_id::text,limit_effective_on::text
      FROM hr.expense_claim_review_cycle WHERE company_id=CAST(@company AS uuid)
        AND employee_id=CAST(@employee AS uuid) AND claim_id=CAST(@claim AS uuid) ORDER BY cycle
    '''),parameters:{'company':company,'employee':employee,'claim':claim});
    final result=<Map<String,dynamic>>[];
    for(final c in cycles) {
      final steps=await tx.execute(Sql.named('''
        SELECT s.step_number,s.reviewer_user_id::text,d.decision,d.reason,d.actor_id::text,d.decided_at::text
        FROM hr.expense_claim_review_step s LEFT JOIN hr.expense_claim_review_decision d
          ON d.company_id=s.company_id AND d.claim_id=s.claim_id AND d.cycle=s.cycle
            AND d.step_number=s.step_number
        WHERE s.company_id=CAST(@company AS uuid) AND s.claim_id=CAST(@claim AS uuid)
          AND s.cycle=@cycle ORDER BY s.step_number
      '''),parameters:{'company':company,'claim':claim,'cycle':c[0]});
      result.add({'cycle':c[0],'revision':c[1],if(!selfService) 'policy_id':c[2],
        'policy_version':c[3],
        if(!selfService) 'submitted_by':c[4],'status':c[5],
        'limit':c[6]==null ? null : {
          if(!selfService) 'policy_id':c[6],'version':c[7],'kind':c[8],'amount':c[9],
          'match_kind':c[10],if(!selfService) 'job_title_id':c[11],
          'effective_on':c[12],
        },'steps':[for(final s in steps){
          'step_number':s[0],if(!selfService) 'reviewer_user_id':s[1],
          'decision':s[2],'reason':s[3],if(!selfService) 'actor_id':s[4],
          'decided_at':s[5],
        }]});
    }
    return {'review_cycles':result};
  });

  Future<Map<String,bool>> capabilities({
    required String actor,required String company,required String employee,String? status,
    String? claim,bool isCreator=false,
    bool selfService = false,
  }) => pool.runTx((tx) async {
    await _actor(tx,actor);
    if(selfService) await _lockIdentityScope(tx,company,employee);
    final rows=await tx.execute(Sql.named('''
      SELECT e.branch_id::text,
        hr.expense_claim_employee_access(CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.read'),
        CASE WHEN e.branch_id IS NULL THEN hr.can_access(CAST(@company AS uuid),'expense.claim.submit')
          ELSE hr.can_access_branch(CAST(@company AS uuid),e.branch_id,'expense.claim.submit') END,
        CASE WHEN e.branch_id IS NULL THEN hr.can_access(CAST(@company AS uuid),'expense.claim.review')
          ELSE hr.can_access_branch(CAST(@company AS uuid),e.branch_id,'expense.claim.review') END,
        CASE WHEN e.branch_id IS NULL THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
          ELSE hr.can_access_branch(CAST(@company AS uuid),e.branch_id,'employee.read_sensitive') END
      FROM hr.expense_claim_employee_snapshot(CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.submit') e
      UNION ALL
      SELECT e.branch_id::text,
        hr.expense_claim_employee_access(CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.read'),
        CASE WHEN e.branch_id IS NULL THEN hr.can_access(CAST(@company AS uuid),'expense.claim.submit')
          ELSE hr.can_access_branch(CAST(@company AS uuid),e.branch_id,'expense.claim.submit') END,
        CASE WHEN e.branch_id IS NULL THEN hr.can_access(CAST(@company AS uuid),'expense.claim.review')
          ELSE hr.can_access_branch(CAST(@company AS uuid),e.branch_id,'expense.claim.review') END,
        CASE WHEN e.branch_id IS NULL THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
          ELSE hr.can_access_branch(CAST(@company AS uuid),e.branch_id,'employee.read_sensitive') END
      FROM hr.expense_claim_employee_snapshot(CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.read') e
      UNION ALL
      SELECT e.branch_id::text,
        hr.expense_claim_employee_access(CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.read'),
        CASE WHEN e.branch_id IS NULL THEN hr.can_access(CAST(@company AS uuid),'expense.claim.submit')
          ELSE hr.can_access_branch(CAST(@company AS uuid),e.branch_id,'expense.claim.submit') END,
        CASE WHEN e.branch_id IS NULL THEN hr.can_access(CAST(@company AS uuid),'expense.claim.review')
          ELSE hr.can_access_branch(CAST(@company AS uuid),e.branch_id,'expense.claim.review') END,
        CASE WHEN e.branch_id IS NULL THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
          ELSE hr.can_access_branch(CAST(@company AS uuid),e.branch_id,'employee.read_sensitive') END
      FROM hr.expense_claim_employee_snapshot(CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.review') e
      LIMIT 1
    '''),parameters:{'company':company,'employee':employee});
    if(rows.isEmpty) throw const OperationDenied();
    final canRead=rows.single[1]==true;
    final sensitive=rows.single[4]==true;
    final canSubmitScope=rows.single[2]==true && sensitive;
    final rowAccessible=claim==null || canRead || isCreator;
    final canSubmit=claim==null
      ? canSubmitScope
      : canSubmitScope && rowAccessible && status=='draft';
    var canReview=rows.single[3]==true && sensitive;
    if(canReview && claim!=null && status=='submitted') {
      final assigned=await tx.execute(Sql.named('''
        SELECT EXISTS(SELECT 1 FROM hr.expense_claim c
          JOIN hr.expense_claim_review_step s ON s.company_id=c.company_id
            AND s.claim_id=c.id AND s.cycle=c.current_cycle
          WHERE c.company_id=CAST(@company AS uuid) AND c.employee_id=CAST(@employee AS uuid)
            AND c.id=CAST(@claim AS uuid) AND c.status='submitted'
            AND s.reviewer_user_id=CAST(@actor AS uuid)
            AND NOT EXISTS(SELECT 1 FROM hr.expense_claim_review_decision d
              WHERE d.company_id=s.company_id AND d.claim_id=s.claim_id
                AND d.cycle=s.cycle AND d.step_number=s.step_number)
            AND NOT EXISTS(SELECT 1 FROM hr.expense_claim_review_step prior
              WHERE prior.company_id=s.company_id AND prior.claim_id=s.claim_id
                AND prior.cycle=s.cycle AND prior.step_number<s.step_number
                AND NOT EXISTS(SELECT 1 FROM hr.expense_claim_review_decision d
                  WHERE d.company_id=prior.company_id AND d.claim_id=prior.claim_id
                    AND d.cycle=prior.cycle AND d.step_number=prior.step_number)))
      '''),parameters:{'company':company,'employee':employee,'claim':claim,'actor':actor});
      canReview=assigned.single[0]==true;
    } else if(claim!=null) {
      canReview=false;
    }
    return {'can_read':canRead,'can_submit':canSubmit,'can_review':canReview,
      'can_resubmit':canSubmitScope && rowAccessible && status=='rejected',
      'can_correct':canSubmitScope && rowAccessible
        && (status=='approved' || status=='rejected')};
  });

  Future<void> _event(Session tx,{
    required String actor,required String company,required String employee,
    required String claim,required int version,required String event,required String operation,
  }) async => tx.execute(Sql.named('''
    INSERT INTO hr.expense_claim_event(company_id,employee_id,claim_id,version,event,actor_id,operation_id)
    VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@claim AS uuid),@version,
      @event,CAST(@actor AS uuid),CAST(@operation AS uuid))
  '''),parameters:{'company':company,'employee':employee,'claim':claim,'version':version,
    'event':event,'actor':actor,'operation':operation});

  Future<void> _audit(Session tx,{
    required String actor,required String company,required String claim,
    required String event,required int version,required int revision,required int cycle,
  }) async => tx.execute(Sql.named('''
    INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
    VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,CAST(@claim AS uuid),CAST(@details AS jsonb))
  '''),parameters:{'company':company,'actor':actor,'action':'expense.claim_$event','claim':claim,
    'details':jsonEncode({'claim_id':claim,'event':event,'version':version,'revision':revision,'cycle':cycle})});

  Future<Map<String, dynamic>> _configEvent(Session tx,{
    required String company,required String? branch,required String type,required String id,
    required int version,required String event,required String actor,required Map<String,dynamic> snapshot,
  }) async {
    await tx.execute(Sql.named('''
      INSERT INTO hr.expense_claim_config_event(company_id,branch_id,resource_type,resource_id,
        version,event,actor_id,operation_id,snapshot)
      VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),@type,CAST(@id AS uuid),@version,
        @event,CAST(@actor AS uuid),CAST(@operation AS uuid),CAST(@snapshot AS jsonb))
    '''),parameters:{'company':company,'branch':branch,'type':type,'id':id,'version':version,
      'event':event,'actor':actor,'operation':await _operationId(tx),'snapshot':jsonEncode(snapshot)});
    return snapshot;
  }

  Future<String> _operationId(Session tx) async {
    final rows=await tx.execute(Sql.named("SELECT current_setting('hr.operation_id',true)"));
    return rows.single[0] as String;
  }

  Future<void> _actor(Session tx,String actor) async {
    await tx.execute(Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),parameters:{'actor':actor});
  }

  Future<void> _requireDetailEmployeeAccess(
    Session tx,String company,String employee,
  ) async {
    final rows=await tx.execute(Sql.named('''
      SELECT hr.expense_claim_employee_access(CAST(@company AS uuid),
          CAST(@employee AS uuid),'expense.claim.read')
        OR hr.expense_claim_employee_access(CAST(@company AS uuid),
          CAST(@employee AS uuid),'expense.claim.submit')
        OR hr.expense_claim_employee_access(CAST(@company AS uuid),
          CAST(@employee AS uuid),'expense.claim.review')
    '''),parameters:{'company':company,'employee':employee});
    if(rows.single[0]!=true) throw const OperationDenied();
  }

  Future<Map<String,dynamic>> _lockIdentityScope(
    Session tx,String company,[String? expectedEmployee],
  ) async {
    final rows=await tx.execute(Sql.named('''
      SELECT employee_id::text,branch_id::text,employee_version
      FROM hr.lock_employee_identity_scope(CAST(@company AS uuid))
    '''),parameters:{'company':company});
    if(rows.isEmpty || (expectedEmployee!=null && rows.single[0]!=expectedEmployee)) {
      throw const OperationDenied();
    }
    return {'employee_id':rows.single[0],'branch_id':rows.single[1],
      'employee_version':rows.single[2]};
  }

  Future<List<String>?> _resolveSelfScope(
    Session tx,String company,String employee,
  ) async {
    final scope=await _lockIdentityScope(tx,company,employee);
    final branch=scope['branch_id'] as String?;
    return branch == null ? null : [branch];
  }

  Future<void> _requireConfig(Session tx,String company,String? branch) async {
    final rows=await tx.execute(Sql.named('''
      SELECT hr.expense_claim_config_access(CAST(@company AS uuid),CAST(@branch AS uuid))
    '''),parameters:{'company':company,'branch':branch});
    if(rows.single[0]!=true) throw const OperationDenied();
  }

  Future<Map<String,bool>> _choiceCapabilities(
    Session tx,String company,String? branch,
  ) async {
    final rows=await tx.execute(Sql.named('''
      SELECT hr.expense_claim_config_access(CAST(@company AS uuid),CAST(@branch AS uuid)),
        CASE WHEN @branch IS NULL THEN
          hr.can_access(CAST(@company AS uuid),'expense.claim.submit')
            AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
        ELSE
          hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'expense.claim.submit')
            AND hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'employee.read_sensitive')
        END
    '''),parameters:{'company':company,'branch':branch});
    return {'can_configure':rows.single[0]==true,'can_read_choices':rows.single[1]==true};
  }

  List<String> _uuidArray(String encoded) => encoded
      .replaceAll('{','').replaceAll('}','').split(',')
      .where((value)=>value.isNotEmpty).toList();
}
