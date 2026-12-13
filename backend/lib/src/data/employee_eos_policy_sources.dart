import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class EmployeeEosPolicySources {
  EmployeeEosPolicySources(this.pool)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (!await _companyAccess(tx, company, 'employee.read_sensitive')) {
      throw const OperationDenied();
    }
    final rows = await tx.execute(
      Sql.named('''SELECT id::text,source_version,source_title,
        jurisdiction_reference,source_reference,source_published_on::text,
        effective_from::text,effective_to::text,content_sha256,
        verification_status,created_by::text,created_at::text
        FROM hr.employee_eos_policy_source_version
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY source_version'''),
      parameters: {'company': company},
    );
    return {
      'sources': [
        for (final row in rows)
          {
            'id': row[0],
            'source_version': row[1],
            'source_title': row[2],
            'jurisdiction_reference': row[3],
            'source_reference': row[4],
            'source_published_on': row[5],
            'effective_from': row[6],
            'effective_to': row[7],
            'content_sha256': row[8],
            'verification_status': row[9],
            'created_by': row[10],
            'created_at': row[11],
          },
      ],
    };
  });

  Future<Map<String, dynamic>> append({
    required String actor,
    required String company,
    required String operation,
    required Map<String, dynamic> source,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopePermissions: const ['employee.manage','employee.read_sensitive'],
    canonicalInput: jsonEncode(['employee.eos.policy_source.append', source]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''SELECT COALESCE(MAX(source_version),0)+1
          FROM hr.employee_eos_policy_source_version
          WHERE company_id=CAST(@company AS uuid)'''),
        parameters: {'company': company},
      );
      final version = rows.single[0] as int;
      final id = _uuidV4();
      final inserted = await tx.execute(
        Sql.named('''INSERT INTO hr.employee_eos_policy_source_version(
          id,company_id,source_version,source_title,jurisdiction_reference,
          source_reference,source_published_on,effective_from,effective_to,
          content_sha256,created_by,operation_id)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),@version,@title,
            @jurisdiction,@reference,CAST(@published AS date),
            CAST(@effective_from AS date),CAST(@effective_to AS date),
            @content_hash,CAST(@actor AS uuid),CAST(@operation AS uuid))
          RETURNING created_at::text'''),
        parameters: {
          'id': id,
          'company': company,
          'version': version,
          'title': source['source_title'],
          'jurisdiction': source['jurisdiction_reference'],
          'reference': source['source_reference'],
          'published': source['source_published_on'],
          'effective_from': source['effective_from'],
          'effective_to': source['effective_to'],
          'content_hash': source['content_sha256'],
          'actor': actor,
          'operation': operation,
        },
      );
      await tx.execute(
        Sql.named('''INSERT INTO hr.audit_event(company_id,user_id,action,
          resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            'employee.eos_policy_source_recorded',CAST(@id AS uuid),
            CAST(@details AS jsonb))'''),
        parameters: {
          'company': company,
          'actor': actor,
          'id': id,
          'details': jsonEncode({
            'source_id': id,
            'source_version': version,
            'verification_status': 'unverified',
          }),
        },
      );
      return {
        'source': {
          'id': id,
          'source_version': version,
          'verification_status': 'unverified',
          'created_by': actor,
          'created_at': inserted.single[0],
        },
      };
    },
  );

  Future<bool> _companyAccess(
    Session tx,
    String company,
    String permission,
  ) async {
    final rows = await tx.execute(
      Sql.named('SELECT hr.can_access(CAST(@company AS uuid),@permission)'),
      parameters: {'company': company, 'permission': permission},
    );
    return rows.single[0] == true;
  }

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
