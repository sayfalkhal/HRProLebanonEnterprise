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
    await _requireConfig(tx, company, branch);
    final rows = await tx.execute(Sql.named('''
      SELECT id::text,branch_id::text,code,label_ar,label_en,label_fr,active,version
      FROM hr.expense_claim_category WHERE company_id=CAST(@company AS uuid)
        AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
      ORDER BY lower(code),id
    '''), parameters: {'company': company, 'branch': branch});
    return {'categories': [for (final r in rows) {
      'id':r[0],'branch_id':r[1],'code':r[2],'label_ar':r[3],
      'label_en':r[4],'label_fr':r[5],'active':r[6],'version':r[7],
    }], 'capabilities': {'can_configure': true}};
  });

  Future<Map<String, dynamic>> currencies({
    required String actor, required String company, required String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireConfig(tx, company, branch);
    final rows = await tx.execute(Sql.named('''
      SELECT branch_id::text,currency,active,version FROM hr.expense_claim_currency
      WHERE company_id=CAST(@company AS uuid)
        AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
      ORDER BY currency
    '''), parameters: {'company': company, 'branch': branch});
    return {'currencies': [for (final r in rows) {
      'branch_id':r[0],'currency':r[1],'active':r[2],'version':r[3],
    }], 'capabilities': {'can_configure': true}};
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
        UPDATE hr.expense_claim_category SET label_ar=@ar,label_en=@en,label_fr=@fr,
          active=@active,version=version+1,updated_by=CAST(@actor AS uuid),updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND code=@code AND version=@version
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
        RETURNING version
      '''),parameters:{'company':company,'branch':branch,'currency':currency,'active':active,'actor':actor});
      await _configEvent(tx,company:company,branch:branch,type:'currency',id:'00000000-0000-0000-0000-000000000000',version:1,
        event:'created',actor:actor,snapshot:{'currency':currency,'active':active});
      return {'currency':{'branch_id':branch,'active':active,'version':rows.single[0]}};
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
        RETURNING version
      '''),parameters:{'company':company,'branch':branch,'currency':currency,'version':version,'active':active,'actor':actor});
      if(rows.isEmpty) throw const OperationConflict();
      final next=rows.single[0] as int;
      await _configEvent(tx,company:company,branch:branch,type:'currency',id:'00000000-0000-0000-0000-000000000000',version:next,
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

  Future<void> _requireConfig(Session tx,String company,String? branch) async {
    final rows=await tx.execute(Sql.named('''
      SELECT hr.expense_claim_config_access(CAST(@company AS uuid),CAST(@branch AS uuid))
    '''),parameters:{'company':company,'branch':branch});
    if(rows.single[0]!=true) throw const OperationDenied();
  }

  List<String> _uuidArray(String encoded) => encoded
      .replaceAll('{','').replaceAll('}','').split(',')
      .where((value)=>value.isNotEmpty).toList();
}
