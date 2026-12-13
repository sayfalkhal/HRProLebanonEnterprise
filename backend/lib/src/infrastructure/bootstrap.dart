import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/passwords.dart';
import 'api.dart';

Future<void> bootstrapFirstAdministrator(Pool<void> pool) async {
  final content = <int>[];
  await for (final chunk in stdin) {
    if (content.length + chunk.length > 4096) {
      throw const FormatException('Bootstrap input too large');
    }
    content.addAll(chunk);
  }
  final data = jsonDecode(utf8.decode(content));
  if (data is! Map<String, dynamic>) {
    throw const FormatException('Invalid bootstrap input');
  }
  final name = _field(data, 'username', 80).toLowerCase();
  if (!Api.usernamePattern.hasMatch(name)) {
    throw const FormatException('Invalid username');
  }
  final secret = data['password'];
  if (secret is! String) throw const FormatException('Invalid password');
  final hash = await Passwords().hash(secret);
  final names = {
    'ar': _field(data, 'name_ar', 160),
    'en': _field(data, 'name_en', 160),
    'fr': _field(data, 'name_fr', 160),
  };
  await pool.runTx((tx) async {
    await tx.execute('LOCK TABLE hr.app_user IN SHARE ROW EXCLUSIVE MODE');
    if ((await tx.execute('SELECT 1 FROM hr.app_user LIMIT 1')).isNotEmpty ||
        (await tx.execute('SELECT 1 FROM hr.company LIMIT 1')).isNotEmpty) {
      throw StateError(
        'Initial administrator can only be created on an empty database',
      );
    }
    final company =
        (await tx.execute(
              Sql.named("""
      INSERT INTO hr.company(code,name_ar,name_en,name_fr)
      VALUES ('MAIN',@ar,@en,@fr) RETURNING id::text
    """),
              parameters: names,
            )).single[0]
            as String;
    final user =
        (await tx.execute(
              Sql.named('''
      INSERT INTO hr.app_user(username,password_hash) VALUES(@name,@hash) RETURNING id::text
    '''),
              parameters: {'name': name, 'hash': hash},
            )).single[0]
            as String;
    await IdempotentOperations.acquireAuthorizationGate(
      tx,
      AuthorizationGate(
        company: company,
        actorIds: [user],
        mode: AuthorizationGateMode.exclusive,
      ),
    );
    await tx.execute(
      Sql.named('''
      INSERT INTO hr.company_role(company_id,role_code,title)
      VALUES(CAST(@company AS uuid),'administrator','Administrator')
    '''),
      parameters: {'company': company},
    );
    await tx.execute(
      Sql.named('''
      INSERT INTO hr.role_permission(company_id,role_code,permission)
      VALUES(CAST(@company AS uuid),'administrator','company.read'),(CAST(@company AS uuid),'administrator','branch.read'),(CAST(@company AS uuid),'administrator','branch.manage'),(CAST(@company AS uuid),'administrator','company.manage'),(CAST(@company AS uuid),'administrator','organization.read'),(CAST(@company AS uuid),'administrator','organization.manage') ON CONFLICT DO NOTHING
    '''),
      parameters: {'company': company},
    );
    await tx.execute(
      Sql.named(
        'INSERT INTO hr.company_creator(user_id) VALUES(CAST(@user AS uuid))',
      ),
      parameters: {'user': user},
    );
    for (final sql in [
      'INSERT INTO hr.membership(company_id,user_id) VALUES(CAST(@company AS uuid),CAST(@user AS uuid))',
      "INSERT INTO hr.user_company_role(company_id,user_id,role_code) VALUES(CAST(@company AS uuid),CAST(@user AS uuid),'administrator')",
      "INSERT INTO hr.audit_event(company_id,user_id,action) VALUES(CAST(@company AS uuid),CAST(@user AS uuid),'host.bootstrap')",
    ]) {
      await tx.execute(
        Sql.named(sql),
        parameters: {'company': company, 'user': user},
      );
    }
  });
  stdout.writeln(jsonEncode({'event': 'initial_administrator_created'}));
}

String _field(Map<String, dynamic> data, String key, int limit) {
  final raw = data[key];
  if (raw is! String) throw FormatException('Invalid $key');
  final value = raw.trim();
  if (value.isEmpty || value.length > limit) {
    throw FormatException('Invalid $key');
  }
  return value;
}
