import 'dart:io';

import '../data/dashboard.dart';
import '../data/store.dart';
import '../application/idempotent_operations.dart';
import 'directory_input.dart';

final class DashboardRequest {
  DashboardRequest(this.store, this.dashboard);

  final Store store;
  final DashboardData dashboard;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/dashboard\$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    if (request.method != 'GET') {
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
      return true;
    }
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      final summary = await dashboard.summary(
        actor: actor,
        company: match.group(1)!.toLowerCase(),
      );
      jsonReply(request.response, 200, summary);
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    }
    return true;
  }
}
