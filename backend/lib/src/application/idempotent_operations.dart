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

enum AuthorizationGateMode { shared, exclusive }

final class AuthorizationGate {
  const AuthorizationGate({
    required this.company,
    required this.actorIds,
    required this.mode,
  });

  final String? company;
  final List<String> actorIds;
  final AuthorizationGateMode mode;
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
    String? scopeEmployee,
    List<String>? scopePermissions,
    List<String>? scopeAnyPermissions,
    bool setBenefitBranchContext = false,
    Future<List<String>?> Function(Session transaction)? resolveScopeBranches,
    bool requireActiveBranches = false,
    AuthorizationGate? authorizationGate,
    Session? withinTransaction,
    void Function()? onReplay,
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
    final normalizedPermissions = scopePermissions == null
        ? null
        : (scopePermissions.toSet().toList()..sort());
    final normalizedAnyPermissions = scopeAnyPermissions == null
        ? null
        : (scopeAnyPermissions.toSet().toList()..sort());
    if (normalizedPermissions != null &&
        (normalizedPermissions.isEmpty ||
            normalizedPermissions.length > 8 ||
            !normalizedPermissions.contains(permission) ||
            normalizedPermissions.any((value) =>
                value.isEmpty || value.length > 128))) {
      throw ArgumentError('Operation permission scope is invalid.');
    }
    if (scopeEmployee != null &&
        (scopeBranches != null || normalizedPermissions == null)) {
      throw ArgumentError('Employee operation scope is invalid.');
    }
    if (scopeAnyPermissions != null &&
        (scopeEmployee == null || normalizedAnyPermissions!.isEmpty ||
            normalizedAnyPermissions.length > 8 ||
            normalizedAnyPermissions.any((value) =>
                value.isEmpty || value.length > 128))) {
      throw ArgumentError('Employee any-of permission scope is invalid.');
    }
    if (resolveScopeBranches != null &&
        (scopeBranches != null || scopeEmployee != null ||
            normalizedPermissions == null)) {
      throw ArgumentError('Resolved operation scope is invalid.');
    }
    Future<Map<String, dynamic>> applyToTransaction(
      Session transaction,
    ) async {
      await transaction.execute(
        Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
        parameters: {'actor': actor},
      );
      if (authorizationGate != null) {
        await acquireAuthorizationGate(transaction, authorizationGate);
      }
      await transaction.execute(
        Sql.named("SELECT set_config('hr.operation_id',@operation,true)"),
        parameters: {'operation': operation},
      );
      List<String>? resolvedScopes = normalizedScopes;
      if (resolveScopeBranches != null) {
        final resolved = await resolveScopeBranches(transaction);
        resolvedScopes = resolved == null
            ? null
            : (resolved.map((branch) => branch.toLowerCase()).toSet().toList()
              ..sort());
        if (resolvedScopes != null &&
            (resolvedScopes.isEmpty ||
                resolvedScopes.length > 512 ||
                resolvedScopes.any(
                  (branch) => !RegExp(
                    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
                  ).hasMatch(branch),
                ))) {
          throw ArgumentError('Resolved operation branch scope is invalid.');
        }
      }
      if (scopeEmployee != null) {
        final resolved = await transaction.execute(
          Sql.named('''
            SELECT branch_id::text
            FROM hr.lock_authorized_employee(
              CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@permissions AS text[]))
          '''),
          parameters: {
            'company': company,
            'employee': scopeEmployee,
            'permissions': normalizedPermissions,
          },
        );
        if (resolved.isEmpty) throw const OperationDenied();
        final branch = resolved.single[0] as String?;
        resolvedScopes = branch == null ? null : [branch.toLowerCase()];
        if (setBenefitBranchContext) {
          await transaction.execute(
            Sql.named("SELECT set_config('hr.benefit_branch_id',@branch,true)"),
            parameters: {'branch': branch ?? ''},
          );
        }
        if (normalizedAnyPermissions != null) {
          final anyAllowed = await transaction.execute(
            Sql.named(resolvedScopes == null
                ? '''
                    SELECT COALESCE(bool_or(hr.can_access(
                      CAST(@company AS uuid),permission)),false)
                    FROM unnest(CAST(@permissions AS text[])) AS scope(permission)
                  '''
                : '''
                    SELECT COALESCE(bool_or(hr.can_access_branch(
                      CAST(@company AS uuid),CAST(@branch AS uuid),permission)),false)
                    FROM unnest(CAST(@permissions AS text[])) AS scope(permission)
                  '''),
            parameters: {
              'company': company,
              'branch': resolvedScopes?.single,
              'permissions': normalizedAnyPermissions,
            },
          );
          if (anyAllowed.single[0] != true) throw const OperationDenied();
        }
      }
      if (requireActiveBranches && resolvedScopes != null) {
        final active = await transaction.execute(
          Sql.named('''
            SELECT COALESCE(bool_and(hr.attendance_branch_is_active(
              CAST(@company AS uuid),scoped.branch_id)),false)
            FROM unnest(CAST(@branches AS uuid[])) AS scoped(branch_id)
          '''),
          parameters: {'company': company, 'branches': resolvedScopes},
        );
        if (active.single[0] != true) throw const OperationConflict();
      }
      if (resolvedScopes == null) {
        final neededPermissions = normalizedPermissions ?? [permission];
        final allowed = await transaction.execute(
          Sql.named('''
            SELECT COALESCE(bool_and(hr.can_access(CAST(@company AS uuid),scope.permission)),false)
            FROM unnest(CAST(@permissions AS text[])) AS scope(permission)
          '''),
          parameters: {'company': company, 'permissions': neededPermissions},
        );
        if (allowed.single[0] != true) throw const OperationDenied();
      } else {
        final neededPermissions = normalizedPermissions ?? [permission];
        final allowed = await transaction.execute(
          Sql.named('''
            SELECT COALESCE(bool_and(hr.can_access_branch(
              CAST(@company AS uuid),branch.branch_id,permission.permission)),false)
            FROM unnest(CAST(@branches AS uuid[])) AS branch(branch_id)
            CROSS JOIN unnest(CAST(@permissions AS text[])) AS permission(permission)
          '''),
          parameters: {
            'company': company,
            'branches': resolvedScopes,
            'permissions': neededPermissions,
          },
        );
        if (allowed.single[0] != true) throw const OperationDenied();
      }

      final digestInput = scopeEmployee != null
          ? normalizedAnyPermissions == null
                ? jsonEncode([canonicalInput, resolvedScopes, normalizedPermissions])
                : jsonEncode([
                    canonicalInput,
                    resolvedScopes,
                    normalizedPermissions,
                    normalizedAnyPermissions,
                  ])
          : normalizedPermissions == null && resolvedScopes != null
          ? jsonEncode([canonicalInput, resolvedScopes])
          : normalizedScopes == null && normalizedPermissions == null
          ? canonicalInput
          : jsonEncode([canonicalInput, resolvedScopes, normalizedPermissions]);
      if (utf8.encode(digestInput).length > 65536) {
        throw ArgumentError('Operation input exceeds the receipt limit.');
      }
      final digest = Uint8List.fromList(
        sha256.convert(utf8.encode(digestInput)).bytes,
      );

      final key = {'company': company, 'actor': actor, 'operation': operation};
      final claimed = await transaction.execute(
        Sql.named('''
        INSERT INTO hr.operation_receipt(
          company_id,user_id,operation_id,permission,request_digest,scope_branch_ids,
          scope_permissions)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),CAST(@operation AS uuid),
          @permission,@digest,CAST(@branches AS uuid[]),CAST(@permissions AS text[]))
        ON CONFLICT (company_id,user_id,operation_id) DO NOTHING
        RETURNING operation_id
      '''),
        parameters: {
          ...key,
          'digest': digest,
          'permission': permission,
          'branches': resolvedScopes,
          'permissions': normalizedPermissions,
        },
      );
      if (claimed.isEmpty) {
        final previous = await transaction.execute(
          Sql.named('''
          SELECT response::text,
            request_digest = @digest AND permission = @permission
              AND scope_branch_ids IS NOT DISTINCT FROM CAST(@branches AS uuid[])
              AND scope_permissions IS NOT DISTINCT FROM CAST(@permissions AS text[])
              AS matches
          FROM hr.operation_receipt
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
            AND operation_id=CAST(@operation AS uuid)
        '''),
          parameters: {
            ...key,
            'digest': digest,
            'permission': permission,
            'branches': resolvedScopes,
            'permissions': normalizedPermissions,
          },
        );
        if (previous.isEmpty ||
            previous.single[1] != true ||
            previous.single[0] == null) {
          throw const OperationConflict();
        }
        onReplay?.call();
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
    }

    if (withinTransaction != null) {
      return applyToTransaction(withinTransaction);
    }
    return pool.runTx(applyToTransaction);
  }

  static Future<void> acquireAuthorizationGate(
    Session transaction,
    AuthorizationGate gate,
  ) async {
    final actorIds = gate.actorIds.map((id) => id.toLowerCase()).toSet().toList()
      ..sort();
    if (actorIds.isEmpty || actorIds.any((id) => !_isUuid(id)) ||
        (gate.company != null && !_isUuid(gate.company!))) {
      throw ArgumentError('Authorization gate scope is invalid.');
    }
    await transaction.execute(
      Sql.named('''
        SELECT hr.l07_lock_authz_scope(
          CAST(@company AS uuid),CAST(@actors AS uuid[]),@mode)
      '''),
      parameters: {
        'company': gate.company,
        'actors': actorIds,
        'mode': gate.mode == AuthorizationGateMode.shared ? 'shared' : 'exclusive',
      },
    );
  }

  Future<Map<String, dynamic>?> readOutcomeInTransaction({
    required Session transaction,
    required String actor,
    required String company,
    required String operation,
    required String permission,
    required String canonicalInput,
    List<String>? scopeBranches,
    List<String>? scopePermissions,
  }) async {
    final prepared = _prepareReceipt(
      canonicalInput: canonicalInput,
      scopeBranches: scopeBranches,
      scopePermissions: scopePermissions,
      permission: permission,
    );
    final rows = await transaction.execute(
      Sql.named('''
        SELECT response::text,
          request_digest=@digest AND permission=@permission
            AND scope_branch_ids IS NOT DISTINCT FROM CAST(@branches AS uuid[])
            AND scope_permissions IS NOT DISTINCT FROM CAST(@permissions AS text[])
            AS matches
        FROM hr.operation_receipt
        WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
          AND operation_id=CAST(@operation AS uuid)
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'operation': operation,
        'permission': permission,
        'digest': prepared.digest,
        'branches': prepared.branches,
        'permissions': prepared.permissions,
      },
    );
    if (rows.isEmpty) return null;
    if (rows.single[1] != true || rows.single[0] == null) {
      throw const OperationConflict();
    }
    final value = jsonDecode(rows.single[0] as String);
    if (value is! Map<String, dynamic>) throw const OperationConflict();
    return value;
  }

  Future<({Map<String, dynamic> result, bool replayed})> storeOutcomeInTransaction({
    required Session transaction,
    required String actor,
    required String company,
    required String operation,
    required String permission,
    required String canonicalInput,
    List<String>? scopeBranches,
    List<String>? scopePermissions,
    required Map<String, dynamic> response,
  }) async {
    final prepared = _prepareReceipt(
      canonicalInput: canonicalInput,
      scopeBranches: scopeBranches,
      scopePermissions: scopePermissions,
      permission: permission,
    );
    final encoded = jsonEncode(response);
    if (utf8.encode(encoded).length > 65536) {
      throw StateError('Operation response exceeds the receipt limit.');
    }
    final key = {'company': company, 'actor': actor, 'operation': operation};
    final claimed = await transaction.execute(
      Sql.named('''
        INSERT INTO hr.operation_receipt(
          company_id,user_id,operation_id,permission,request_digest,scope_branch_ids,
          scope_permissions)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),CAST(@operation AS uuid),
          @permission,@digest,CAST(@branches AS uuid[]),CAST(@permissions AS text[]))
        ON CONFLICT (company_id,user_id,operation_id) DO NOTHING
        RETURNING operation_id
      '''),
      parameters: {
        ...key,
        'permission': permission,
        'digest': prepared.digest,
        'branches': prepared.branches,
        'permissions': prepared.permissions,
      },
    );
    if (claimed.isEmpty) {
      final previous = await readOutcomeInTransaction(
        transaction: transaction,
        actor: actor,
        company: company,
        operation: operation,
        permission: permission,
        canonicalInput: canonicalInput,
        scopeBranches: scopeBranches,
        scopePermissions: scopePermissions,
      );
      if (previous == null) throw const OperationConflict();
      return (result: previous, replayed: true);
    }
    await transaction.execute(
      Sql.named('''
        UPDATE hr.operation_receipt SET response=CAST(@response AS jsonb)
        WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
          AND operation_id=CAST(@operation AS uuid) AND response IS NULL
      '''),
      parameters: {...key, 'response': encoded},
    );
    return (result: response, replayed: false);
  }

  ({Uint8List digest, List<String>? branches, List<String>? permissions})
  _prepareReceipt({
    required String canonicalInput,
    required String permission,
    List<String>? scopeBranches,
    List<String>? scopePermissions,
  }) {
    if (utf8.encode(canonicalInput).length > 65536) {
      throw ArgumentError('Operation input exceeds the receipt limit.');
    }
    final branches = scopeBranches == null
        ? null
        : (scopeBranches.map((value) => value.toLowerCase()).toSet().toList()..sort());
    if (branches != null && (branches.isEmpty || branches.length > 512 || branches.any((id) => !_isUuid(id)))) {
      throw ArgumentError('Operation branch scope is invalid.');
    }
    final permissions = scopePermissions == null
        ? null
        : (scopePermissions.toSet().toList()..sort());
    if (permissions != null &&
        (permissions.isEmpty || permissions.length > 8 ||
            !permissions.contains(permission) ||
            permissions.any((value) => value.isEmpty || value.length > 128))) {
      throw ArgumentError('Operation permission scope is invalid.');
    }
    final digestInput = permissions == null && branches == null
        ? canonicalInput
        : permissions == null
        ? jsonEncode([canonicalInput, branches])
        : jsonEncode([canonicalInput, branches, permissions]);
    if (utf8.encode(digestInput).length > 65536) {
      throw ArgumentError('Operation input exceeds the receipt limit.');
    }
    return (
      digest: Uint8List.fromList(sha256.convert(utf8.encode(digestInput)).bytes),
      branches: branches,
      permissions: permissions,
    );
  }

  static bool _isUuid(String value) => RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
  ).hasMatch(value);
}
