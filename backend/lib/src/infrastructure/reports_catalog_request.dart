import 'dart:io';

import '../data/reports_catalog.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class ReportsCatalogRequest {
  ReportsCatalogRequest(this.store, this.catalog);

  final Store store;
  final ReportsCatalog catalog;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/reports/catalog$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    if (request.method != 'GET') {
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
      return true;
    }
    if (request.uri.queryParameters.isNotEmpty) {
      jsonReply(request.response, 400, {'error': 'invalid_report_catalog_request'});
      return true;
    }

    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }

    final catalogResult = await catalog.list(
      actor: actor,
      company: match.group(1)!.toLowerCase(),
    );
    jsonReply(request.response, 200, catalogResult);
    return true;
  }
}
