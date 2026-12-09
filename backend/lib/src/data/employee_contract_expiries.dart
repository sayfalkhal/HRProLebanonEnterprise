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
    required List<int> sessionDigest,
    int limit = 100,
    Map<String, dynamic>? cursor,
  }) {
    if (limit < 1 || limit > 500) {
      throw ArgumentError.value(
        limit,
        'limit',
        'Expected a value from 1 to 500.',
      );
    }
    return pool.runTx((tx) async {
      await tx.execute('SET TRANSACTION ISOLATION LEVEL READ COMMITTED');
      await _actor(tx, actor);
      final rows = await tx.execute(
        Sql.named('''
          SELECT hr.contract_expiry_alert_page(
            CAST(@company AS uuid),@session_digest,@limit,CAST(@cursor AS jsonb)
          )::text
        '''),
        parameters: {
          'company': company,
          'session_digest': sessionDigest,
          'limit': limit,
          'cursor': cursor == null ? null : jsonEncode(cursor),
        },
      );
      final response =
          jsonDecode(rows.single[0] as String) as Map<String, dynamic>;
      final nextCursor = response['next_cursor'];
      if (nextCursor is Map<String, dynamic>) {
        response['next_cursor'] = base64Url
            .encode(utf8.encode(jsonEncode(nextCursor)))
            .replaceAll('=', '');
      }
      return response;
    });
  }

  Future<Map<String, dynamic>> configure({
    required String actor,
    required String company,
    required String operation,
    required int noticeDays,
  }) {
    if (noticeDays < 1 || noticeDays > 365) {
      throw ArgumentError.value(
        noticeDays,
        'noticeDays',
        'Expected a value from 1 to 365.',
      );
    }
    return operations.apply(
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
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }
}
