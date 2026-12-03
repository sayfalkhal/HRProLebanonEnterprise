import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class EmployeeContractExpiries {
  EmployeeContractExpiries(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    int limit = 100,
    int offset = 0,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final permission = await tx.execute(
      Sql.named(
        "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')",
      ),
      parameters: {'company': company},
    );
    if (permission.single[0] != true) throw const OperationDenied();
    final settings = await tx.execute(
      Sql.named('''
        SELECT notice_days FROM hr.contract_expiry_settings
        WHERE company_id=CAST(@company AS uuid)
      '''),
      parameters: {'company': company},
    );
    final noticeDays = settings.isEmpty ? 30 : settings.single[0] as int;
    final rows = await tx.execute(
      Sql.named('''
        SELECT e.id::text,e.employee_no,c.id::text,c.contract_type,
          c.ends_on::text,
          (c.ends_on-(now() AT TIME ZONE 'Asia/Beirut')::date)::integer AS days_remaining
        FROM hr.employee_contract c
        JOIN hr.employee e ON e.company_id=c.company_id AND e.id=c.employee_id
        WHERE c.company_id=CAST(@company AS uuid)
          AND c.contract_type='fixed_term' AND c.status='signed'
          AND c.ends_on >= (now() AT TIME ZONE 'Asia/Beirut')::date
          AND c.ends_on <= (now() AT TIME ZONE 'Asia/Beirut')::date
            + CAST(@days AS integer)
          AND e.archived_at IS NULL
        ORDER BY c.ends_on,e.employee_no,c.id
        LIMIT @fetch_limit OFFSET @offset
      '''),
      parameters: {
        'company': company,
        'days': noticeDays,
        'fetch_limit': limit + 1,
        'offset': offset,
      },
    );
    final hasMore = rows.length > limit;
    final pageRows = hasMore ? rows.take(limit) : rows;
    final contracts = [
      for (final row in pageRows)
        {
          'employee_id': row[0],
          'employee_no': row[1],
          'contract_id': row[2],
          'contract_type': row[3],
          'ends_on': row[4],
          'days_remaining': row[5],
        },
    ];
    return {
      'notice_days': noticeDays,
      'notice_days_visible': true,
      'contracts': contracts,
      'limit': limit,
      'offset': offset,
      'has_more': hasMore,
      'next_offset': hasMore ? offset + contracts.length : null,
    };
  });

  Future<Map<String, dynamic>> configure({
    required String actor,
    required String company,
    required String operation,
    required int noticeDays,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['contract.expiry.notice_days', noticeDays]),
    mutate: (tx) async {
      await _actor(tx, actor);
      final permission = await tx.execute(
        Sql.named(
          "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company},
      );
      if (permission.single[0] != true) throw const OperationDenied();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.contract_expiry_settings(company_id,notice_days,updated_by)
          VALUES(CAST(@company AS uuid),@days,CAST(@actor AS uuid))
          ON CONFLICT(company_id) DO UPDATE SET notice_days=EXCLUDED.notice_days,
            updated_by=EXCLUDED.updated_by,updated_at=now()
        '''),
        parameters: {'company': company, 'days': noticeDays, 'actor': actor},
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            'employee.contract_expiry_window_changed',CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'details': jsonEncode({'notice_days': noticeDays}),
        },
      );
      return {'notice_days': noticeDays};
    },
  );

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }
}
