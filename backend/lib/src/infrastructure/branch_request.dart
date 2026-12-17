import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/branches.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class BranchRequest {
  BranchRequest(this.store) : branches = Branches(store.pool);
  final Store store;
  final Branches branches;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/branches(?:/($directoryUuid))?',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!;
    final branch = match.group(2);
    final res = request.response;
    final bearer = bearerToken(request);
    final actor = bearer == null ? null : await store.sessionUser(bearer);
    if (actor == null) {
      jsonReply(res, 401, {'error': 'unauthorized'});
      return true;
    }
    if (request.uri.hasQuery) {
      throw const FormatException('Branch query parameters are not supported');
    }
    try {
      if (request.method == 'GET' && branch == null) {
        final result = await branches.list(actor, company);
        jsonReply(res, 200, {
          'branches': result.items,
          'can_manage': result.canManage,
        });
        return true;
      }
      final method = request.method;
      if ((branch == null && method != 'POST') ||
          (branch != null && method != 'PUT' && method != 'DELETE')) {
        jsonReply(res, 405, {'error': 'method_not_allowed'});
        return true;
      }
      final operation = operationId(request);
      final fields = method == 'DELETE' ? null : await directoryFields(request);
      final version = branch == null ? null : expectedVersion(request);
      final record = branch == null
          ? await branches.create(
              actor: actor,
              company: company,
              operation: operation,
              fields: fields!,
            )
          : await branches.change(
              actor: actor,
              company: company,
              branch: branch,
              operation: operation,
              version: version!,
              fields: fields,
            );
      jsonReply(res, branch == null ? 201 : 200, {'branch': record});
    } on OperationDenied {
      jsonReply(res, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(res, 409, {'error': 'operation_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case 'P0410':
          jsonReply(res, 409, {'error': 'branch_has_active_employees'});
        case '23505' || 'P0409':
          jsonReply(res, 409, {'error': 'branch_conflict'});
        default:
          rethrow;
      }
    }
    return true;
  }
}
