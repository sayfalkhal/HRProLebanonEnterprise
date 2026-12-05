import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import 'expense_claims.dart';

/// Versioned, exact-scope expense claim limit configuration.
final class ExpenseClaimLimits {
  ExpenseClaimLimits(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireConfig(tx, company, branch);
    final rows = await tx.execute(Sql.named('''
      SELECT id::text,branch_id::text,category_id::text,currency,job_title_id::text,
        effective_from::text,effective_to::text,limit_kind,maximum_amount::text,
        active,version
      FROM hr.expense_claim_limit_policy
      WHERE company_id=CAST(@company AS uuid)
        AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
      ORDER BY category_id,currency,job_title_id NULLS FIRST,effective_from,id
    '''), parameters: {'company': company, 'branch': branch});
    return {
      'limits': [for (final row in rows) _record(row)],
      'capabilities': {'can_configure': true},
    };
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String? branch,
    required String operation,
    required String category,
    required String currency,
    required String? jobTitle,
    required String effectiveFrom,
    required String? effectiveTo,
    required String kind,
    required String? amount,
    required bool active,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'expense.claim.configure',
    scopePermissions: const ['expense.claim.configure'],
    scopeBranches: branch == null ? null : [branch],
    canonicalInput: jsonEncode([
      'expense.claim.limit.create', branch, category, currency, jobTitle,
      effectiveFrom, effectiveTo, kind, amount, active,
    ]),
    mutate: (tx) async {
      await _actor(tx, actor);
      final rows = await tx.execute(Sql.named('''
        INSERT INTO hr.expense_claim_limit_policy(company_id,branch_id,category_id,currency,
          job_title_id,effective_from,effective_to,limit_kind,maximum_amount,active,version,
          operation_id,created_by,updated_by)
        VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@category AS uuid),@currency,
          CAST(@jobTitle AS uuid),CAST(@effectiveFrom AS date),CAST(@effectiveTo AS date),@kind,
          CAST(@amount AS numeric),@active,1,CAST(@operation AS uuid),CAST(@actor AS uuid),
          CAST(@actor AS uuid))
        RETURNING id::text,branch_id::text,category_id::text,currency,job_title_id::text,
          effective_from::text,effective_to::text,limit_kind,maximum_amount::text,active,version
      '''), parameters: {
        'company': company, 'branch': branch, 'category': category,
        'currency': currency, 'jobTitle': jobTitle,
        'effectiveFrom': effectiveFrom, 'effectiveTo': effectiveTo,
        'kind': kind, 'amount': amount, 'active': active,
        'operation': operation, 'actor': actor,
      });
      final row = rows.single;
      await _event(tx, actor: actor, company: company, branch: branch,
        operation: operation, id: row[0] as String, version: 1,
        event: 'created', snapshot: _snapshot(row));
      return {'limit': _record(row)};
    },
  );

  Future<Map<String, dynamic>> update({
    required String actor,
    required String company,
    required String? branch,
    required String operation,
    required String id,
    required int version,
    required String effectiveFrom,
    required String? effectiveTo,
    required String kind,
    required String? amount,
    required bool active,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'expense.claim.configure',
    scopePermissions: const ['expense.claim.configure'],
    scopeBranches: branch == null ? null : [branch],
    canonicalInput: jsonEncode([
      'expense.claim.limit.update', id, branch, version, effectiveFrom,
      effectiveTo, kind, amount, active,
    ]),
    mutate: (tx) async {
      await _actor(tx, actor);
      final rows = await tx.execute(Sql.named('''
        SELECT id::text,branch_id::text,category_id::text,currency,job_title_id::text,
          effective_from::text,effective_to::text,limit_kind,maximum_amount::text,active,version
        FROM hr.update_expense_claim_limit_policy(
          CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@id AS uuid),@version,
          CAST(@effectiveFrom AS date),CAST(@effectiveTo AS date),@kind,
          CAST(@amount AS numeric),@active)
      '''), parameters: {
        'company': company, 'branch': branch, 'id': id, 'version': version,
        'effectiveFrom': effectiveFrom, 'effectiveTo': effectiveTo,
        'kind': kind, 'amount': amount, 'active': active,
      });
      if (rows.isEmpty) throw const OperationConflict();
      final row = rows.single;
      await _event(tx, actor: actor, company: company, branch: branch,
        operation: operation, id: id, version: row[10] as int,
        event: 'updated', snapshot: _snapshot(row));
      return {'limit': _record(row)};
    },
  );

  Map<String, dynamic> _record(List<dynamic> row) => {
    'id': row[0], 'branch_id': row[1], 'category_id': row[2],
    'currency': row[3], 'job_title_id': row[4],
    'effective_from': row[5], 'effective_to': row[6],
    'limit_kind': row[7], 'maximum_amount': row[8],
    'active': row[9], 'version': row[10],
  };

  Map<String, dynamic> _snapshot(List<dynamic> row) => {
    ..._record(row),
  };

  Future<void> _event(Session tx, {
    required String actor,
    required String company,
    required String? branch,
    required String operation,
    required String id,
    required int version,
    required String event,
    required Map<String, dynamic> snapshot,
  }) async {
    await tx.execute(Sql.named('''
      INSERT INTO hr.expense_claim_config_event(company_id,branch_id,resource_type,
        resource_id,version,event,actor_id,operation_id,snapshot)
      VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),'limit_policy',CAST(@id AS uuid),
        @version,@event,CAST(@actor AS uuid),CAST(@operation AS uuid),CAST(@snapshot AS jsonb))
    '''), parameters: {
      'company': company, 'branch': branch, 'id': id, 'version': version,
      'event': event, 'actor': actor, 'operation': operation,
      'snapshot': jsonEncode(snapshot),
    });
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor});
  }

  Future<void> _requireConfig(Session tx, String company, String? branch) async {
    final rows = await tx.execute(Sql.named('''
      SELECT hr.expense_claim_config_access(CAST(@company AS uuid),CAST(@branch AS uuid))
    '''), parameters: {'company': company, 'branch': branch});
    if (rows.single[0] != true) throw const OperationDenied();
  }
}
