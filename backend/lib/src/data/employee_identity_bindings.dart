import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class IdentityBindingTargetUnavailable implements Exception {
  const IdentityBindingTargetUnavailable();
}

final class IdentityBindingNotFound implements Exception {
  const IdentityBindingNotFound();
}

final class EmployeeIdentityBindings {
  EmployeeIdentityBindings(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final allowed = await tx.execute(
      Sql.named("SELECT hr.can_access(CAST(@company AS uuid),'company.manage')"),
      parameters: {'company': company},
    );
    if (allowed.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,employee_id::text,user_id::text,status,version,
          created_at::text,revoked_at::text
        FROM hr.employee_identity_binding
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY created_at DESC,id
      '''),
      parameters: {'company': company},
    );
    return {
      'bindings': rows.map((row) => {
        'id': row[0], 'employee_id': row[1], 'user_id': row[2],
        'status': row[3], 'version': row[4], 'created_at': row[5],
        'revoked_at': row[6],
      }).toList(),
    };
  });

  Future<Map<String, dynamic>> bind({
    required String actor,
    required String company,
    required String employee,
    required String user,
    required String operation,
    required int expected,
    void Function()? onReplay,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'company.manage',
    canonicalInput: jsonEncode([
      'employee.identity_binding.create', employee, user, expected,
    ]),
    authorizationGate: AuthorizationGate(
      company: company,
      actorIds: [actor, user],
      mode: AuthorizationGateMode.exclusive,
    ),
    onReplay: onReplay,
    mutate: (tx) async {
      if (expected != 1) throw const OperationConflict();
      await tx.execute(
        Sql.named('''SELECT pg_advisory_xact_lock(
          hashtextextended(@company||':identity-binding',0))'''),
        parameters: {'company': company},
      );
      final target = await tx.execute(
        Sql.named('''
          SELECT e.id FROM hr.employee e
          JOIN hr.membership m ON m.company_id=e.company_id
          JOIN hr.app_user u ON u.id=m.user_id
          WHERE e.company_id=CAST(@company AS uuid)
            AND e.id=CAST(@employee AS uuid) AND e.status='active'
            AND e.archived_at IS NULL AND m.user_id=CAST(@user AS uuid)
            AND u.disabled_at IS NULL
          FOR SHARE OF e,m,u
        '''),
        parameters: {'company': company, 'employee': employee, 'user': user},
      );
      if (target.isEmpty) throw const IdentityBindingTargetUnavailable();
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_identity_binding(
            id,company_id,employee_id,user_id,status,version,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),
            CAST(@employee AS uuid),CAST(@user AS uuid),'active',1,
            CAST(@actor AS uuid))
          RETURNING id::text,employee_id::text,user_id::text,status,version
        '''),
        parameters: {
          'id': id, 'company': company, 'employee': employee,
          'user': user, 'actor': actor,
        },
      );
      final row = rows.single;
      return {'id': row[0], 'employee_id': row[1], 'user_id': row[2],
        'status': row[3], 'version': row[4]};
    },
  );

  Future<Map<String, dynamic>> revoke({
    required String actor,
    required String company,
    required String binding,
    required String operation,
    required int expected,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'company.manage',
    canonicalInput: jsonEncode([
      'employee.identity_binding.revoke', binding, expected,
    ]),
    authorizationGate: AuthorizationGate(
      company: company,
      actorIds: [actor],
      mode: AuthorizationGateMode.exclusive,
    ),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          SELECT version,status FROM hr.employee_identity_binding
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@binding AS uuid) FOR UPDATE
        '''),
        parameters: {'company': company, 'binding': binding},
      );
      if (rows.isEmpty) throw const IdentityBindingNotFound();
      final current = rows.single[0] as int;
      if (rows.single[1] != 'active' || current != expected) {
        throw const OperationConflict();
      }
      final changed = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_identity_binding SET status='revoked',
            version=version+1,revoked_by=CAST(@actor AS uuid),revoked_at=now(),
            revocation_reason='revoked'
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@binding AS uuid)
          RETURNING id::text,status,version
        '''),
        parameters: {'company': company, 'binding': binding, 'actor': actor},
      );
      final row = changed.single;
      return {'id': row[0], 'status': row[1], 'version': row[2]};
    },
  );

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
