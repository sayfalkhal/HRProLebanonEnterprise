import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';

final class OperationConflict implements Exception {
  const OperationConflict();
}

final class OperationDenied implements Exception {
  const OperationDenied();
}

/// Runs a company mutation and records its response in the same transaction.
///
/// The route must authorize the action again for each attempt. Only a successful
/// mutation is persisted. When [scopeBranches] is set, every normalized branch
/// is authorized before a receipt can be replayed. The caller supplies canonical
/// input and a stable UUID created before the first attempt.
final class IdempotentOperations {
  const IdempotentOperations(this.pool);
  final Pool<void> pool;

  Future<Map<String, dynamic>> apply({
    required String actor,
    required String company,
    required String operation,
    required String permission,
    required String canonicalInput,
    List<String>? scopeBranches,
    required Future<Map<String, dynamic>> Function(Session transaction) mutate,
  }) async {
    if (utf8.encode(canonicalInput).length > 65536) {
      throw ArgumentError('Operation input exceeds the receipt limit.');
    }
    final normalizedScopes = scopeBranches == null
        ? null
        : (scopeBranches.map((branch) => branch.toLowerCase()).toSet().toList()
          ..sort());
    if (normalizedScopes != null &&
        (normalizedScopes.isEmpty ||
            normalizedScopes.length > 512 ||
            normalizedScopes.any(
              (branch) => !RegExp(
                r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
              ).hasMatch(branch),
            ))) {
      throw ArgumentError('Operation branch scope is invalid.');
    }
    final digestInput = normalizedScopes == null
        ? canonicalInput
        : jsonEncode([canonicalInput, normalizedScopes]);
    if (utf8.encode(digestInput).length > 65536) {
      throw ArgumentError('Operation input exceeds the receipt limit.');
    }
    final digest = Uint8List.fromList(sha256.convert(utf8.encode(digestInput)).bytes);
    return pool.runTx((transaction) async {
      await transaction.execute(
        Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
        parameters: {'actor': actor},
      );
      await transaction.execute(
        Sql.named("SELECT set_config('hr.operation_id',@operation,true)"),
        parameters: {'operation': operation},
      );
      if (normalizedScopes == null) {
        final allowed = await transaction.execute(
          Sql.named('SELECT hr.can_access(CAST(@company AS uuid),@permission)'),
          parameters: {'company': company, 'permission': permission},
        );
        if (allowed.single[0] != true) throw const OperationDenied();
      } else {
        final allowed = await transaction.execute(
          Sql.named('''
            SELECT COALESCE(bool_and(hr.can_access_branch(
              CAST(@company AS uuid),scope.branch_id,@permission)),false)
            FROM unnest(CAST(@branches AS uuid[])) AS scope(branch_id)
          '''),
          parameters: {
            'company': company,
            'permission': permission,
            'branches': normalizedScopes,
          },
        );
        if (allowed.single[0] != true) throw const OperationDenied();
      }

      final key = {'company': company, 'actor': actor, 'operation': operation};
      final claimed = await transaction.execute(
        Sql.named('''
        INSERT INTO hr.operation_receipt(
          company_id,user_id,operation_id,permission,request_digest,scope_branch_ids)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),CAST(@operation AS uuid),
          @permission,@digest,CAST(@branches AS uuid[]))
        ON CONFLICT (company_id,user_id,operation_id) DO NOTHING
        RETURNING operation_id
      '''),
        parameters: {
          ...key,
          'digest': digest,
          'permission': permission,
          'branches': normalizedScopes,
        },
      );
      if (claimed.isEmpty) {
        final previous = await transaction.execute(
          Sql.named('''
          SELECT response::text,
            request_digest = @digest AND permission = @permission
              AND scope_branch_ids IS NOT DISTINCT FROM CAST(@branches AS uuid[])
              AS matches
          FROM hr.operation_receipt
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
            AND operation_id=CAST(@operation AS uuid)
        '''),
          parameters: {
            ...key,
            'digest': digest,
            'permission': permission,
            'branches': normalizedScopes,
          },
        );
        if (previous.isEmpty ||
            previous.single[1] != true ||
            previous.single[0] == null) {
          throw const OperationConflict();
        }
        return jsonDecode(previous.single[0] as String) as Map<String, dynamic>;
      }

      final response = await mutate(transaction);
      final encoded = jsonEncode(response);
      if (utf8.encode(encoded).length > 65536) {
        throw StateError('Operation response exceeds the receipt limit.');
      }
      await transaction.execute(
        Sql.named('''
        UPDATE hr.operation_receipt SET response=CAST(@response AS jsonb)
        WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
          AND operation_id=CAST(@operation AS uuid) AND response IS NULL
      '''),
        parameters: {...key, 'response': encoded},
      );
      return response;
    });
  }
}
