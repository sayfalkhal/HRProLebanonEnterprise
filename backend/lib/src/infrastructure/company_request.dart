import 'dart:io';
import 'package:postgres/postgres.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class CompanyRequest {
  CompanyRequest(this.store);
  final Store store;
  static final _route = RegExp(
    '/v1/companies(?:/($directoryUuid))?\$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null) return false;
    final id = match.group(1);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    final res = request.response;
    if (actor == null) {
      jsonReply(res, 401, {'error': 'unauthorized'});
      return true;
    }
    final action = switch ((request.method, id)) {
      ('POST', null) => 'create',
      ('PUT', String()) => 'edit',
      ('DELETE', String()) => 'archive',
      _ => null,
    };
    if (action == null) {
      jsonReply(res, 405, {'error': 'method_not_allowed'});
      return true;
    }
    try {
      final row = await store.writeCompany(
        actor,
        action,
        id,
        id == null ? null : expectedVersion(request),
        operationId(request),
        action == 'archive'
            ? null
            : await directoryFields(request, company: true),
      );
      jsonReply(res, id == null ? 201 : 200, {'company': row});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(res, 403, {'error': 'forbidden'});
        case '23505' || 'P0409':
          jsonReply(res, 409, {'error': 'company_conflict'});
        default:
          rethrow;
      }
    }
    return true;
  }
}
