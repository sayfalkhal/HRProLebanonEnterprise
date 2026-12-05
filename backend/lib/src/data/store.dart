import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/passwords.dart';

typedef Account = ({String id, String passwordHash, bool enabled});

class Store {
  Store(this.pool);
  final Pool<void> pool;
  static const sessionLifetime = Duration(hours: 8);

  Future<void> ping() async => pool.execute('SELECT 1');

  Future<Account?> account(String name) async {
    final rows = await pool.execute(
      Sql.named(
        'SELECT id::text, password_hash, disabled_at IS NULL FROM hr.app_user WHERE username=@name',
      ),
      parameters: {'name': name},
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (
      id: row[0] as String,
      passwordHash: row[1] as String,
      enabled: row[2] as bool,
    );
  }

  Future<String> createSession(String userId) async {
    final token = base64UrlEncode(randomBytes(32)).replaceAll('=', '');
    final deadline = DateTime.now().toUtc().add(sessionLifetime);
    await pool.runTx((tx) async {
      await _actor(tx, userId);
      await IdempotentOperations.acquireAuthorizationGate(
        tx,
        AuthorizationGate(
          company: null,
          actorIds: [userId],
          mode: AuthorizationGateMode.exclusive,
        ),
      );
      if (await tx
          .execute(
            Sql.named('''
        INSERT INTO hr.session (token_digest, user_id, expires_at)
        SELECT @digest, id, @expires FROM hr.app_user
        WHERE id=CAST(@id AS uuid) AND disabled_at IS NULL
        RETURNING user_id
      '''),
            parameters: {
              'id': userId,
              'expires': deadline,
              'digest': _digest(token),
            },
          )
          .then((r) => r.isEmpty)) {
        throw StateError('Account unavailable');
      }
      await _audit(tx, userId, 'auth.login');
    });
    return token;
  }

  Future<String?> sessionUser(String token) async {
    final rows = await pool.execute(
      Sql.named('''
      SELECT s.user_id::text FROM hr.session s JOIN hr.app_user u ON u.id=s.user_id
      WHERE s.token_digest=@digest AND s.revoked_at IS NULL AND s.expires_at>now()
        AND u.disabled_at IS NULL
    '''),
      parameters: {'digest': _digest(token)},
    );
    return rows.isEmpty ? null : rows.single[0] as String;
  }

  Future<bool> reauthenticate({
    required String token,
    required String userId,
    required String password,
    required Passwords passwords,
  }) async {
    final rows = await pool.execute(
      Sql.named('''
        SELECT u.password_hash FROM hr.session s
        JOIN hr.app_user u ON u.id=s.user_id
        WHERE s.token_digest=@digest AND s.user_id=CAST(@user AS uuid)
          AND s.revoked_at IS NULL AND s.expires_at>now()
          AND u.disabled_at IS NULL
      '''),
      parameters: {'digest': _digest(token), 'user': userId},
    );
    return rows.isNotEmpty &&
        await passwords.verify(password, rows.single[0] as String);
  }

  Uint8List sessionDigestForToken(String token) => _digest(token);

  Future<void> revoke(String token, String userId) async {
    await pool.runTx((tx) async {
      await _actor(tx, userId);
      await IdempotentOperations.acquireAuthorizationGate(
        tx,
        AuthorizationGate(
          company: null,
          actorIds: [userId],
          mode: AuthorizationGateMode.exclusive,
        ),
      );
      final updated = await tx.execute(
        Sql.named('''
        UPDATE hr.session SET revoked_at=now()
        WHERE token_digest=@digest AND user_id=CAST(@id AS uuid) AND revoked_at IS NULL
        RETURNING user_id
      '''),
        parameters: {'digest': _digest(token), 'id': userId},
      );
      if (updated.isNotEmpty) {
        await _audit(tx, userId, 'auth.logout');
      }
    });
  }

  Future<Map<String, dynamic>> companyDirectory(String userId) => pool.runTx((
    tx,
  ) async {
    await _actor(tx, userId);
    final rows = await tx.execute("""
      SELECT id::text,code,name_ar,name_en,name_fr,version,tax_number,registration_number,
        nssf_number,address,phone,currency,version,
        hr.can_access(id,'company.manage') AS can_manage,
        hr.can_access(id,'employee.manage') AS can_manage_employees,
        hr.can_access(id,'employee.read_sensitive') AS can_read_sensitive,
        (hr.can_access(id,'organization.read') OR hr.can_access(id,'organization.manage')) AS can_read_organization,
        hr.can_access(id,'organization.manage') AS can_manage_organization
      FROM hr.company ORDER BY code
    """);
    final creator = await tx.execute(
      'SELECT EXISTS(SELECT 1 FROM hr.company_creator WHERE user_id=hr.actor_id())',
    );
    return {
      'companies': rows.map((row) => row.toColumnMap()).toList(),
      'can_create': creator.single[0],
    };
  });

  Future<Map<String, dynamic>> writeCompany(
    String actor,
    String action,
    String? id,
    int? version,
    String operation,
    Map<String, String>? fields,
  ) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final row = await tx.execute(
      Sql.named('''
      SELECT hr.write_company(@action,CAST(@id AS uuid),CAST(@version AS integer),
        CAST(@operation AS uuid),CAST(@fields AS jsonb))::text
    '''),
      parameters: {
        'action': action,
        'id': id,
        'version': version,
        'operation': operation,
        'fields': jsonEncode(fields),
      },
    );
    return jsonDecode(row.single[0] as String) as Map<String, dynamic>;
  });

  Future<void> _actor(Session tx, String userId) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id', @actor, true)"),
      parameters: {'actor': userId},
    );
  }

  Future<void> _audit(Session tx, String userId, String action) async {
    await tx.execute(
      Sql.named(
        'INSERT INTO hr.audit_event(user_id,action) VALUES (CAST(@id AS uuid),@action)',
      ),
      parameters: {'id': userId, 'action': action},
    );
  }

  Uint8List _digest(String token) =>
      Uint8List.fromList(sha256.convert(ascii.encode(token)).bytes);
}
