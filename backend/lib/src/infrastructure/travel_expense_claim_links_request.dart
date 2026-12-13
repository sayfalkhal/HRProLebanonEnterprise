import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/store.dart';
import '../data/travel_expense_claim_links.dart';
import 'directory_input.dart';

final class TravelExpenseClaimLinksRequest {
  TravelExpenseClaimLinksRequest(this.store, this.links);

  final Store store;
  final TravelExpenseClaimLinks links;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/travel/requests/($directoryUuid)/expense-claims$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final travelRequest = match.group(2)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.uri.queryParametersAll.isNotEmpty) {
        throw const FormatException('Unknown travel claim link query');
      }
      if (request.method == 'GET') {
        jsonReply(request.response, 200, await links.list(
          actor: actor,
          company: company,
          travelRequest: travelRequest,
        ));
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        if (body.keys.toSet().difference({'claim_id', 'claim_version'}).isNotEmpty ||
            body.keys.toSet().length != 2 ||
            !body.keys.toSet().containsAll({'claim_id', 'claim_version'})) {
          throw const FormatException('Invalid travel claim link body');
        }
        final claim = _uuid(body['claim_id'], 'claim_id');
        final claimVersion = _version(body['claim_version'], 'claim_version');
        final value = await links.link(
          actor: actor,
          company: company,
          travelRequest: travelRequest,
          claim: claim,
          claimVersion: claimVersion,
          travelVersion: expectedVersion(request),
          operation: operationId(request),
        );
        jsonReply(request.response, 201, value);
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'travel_claim_link_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_travel_claim_link'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0002' || 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'travel_claim_link_conflict'});
        case '23503' || '23514' || '22P02':
          jsonReply(request.response, 400, {'error': 'invalid_travel_claim_link'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Body too large');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Object required');
    }
    return value;
  }

  String _uuid(Object? value, String name) {
    if (value is! String ||
        !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $name');
    }
    return value.toLowerCase();
  }

  int _version(Object? value, String name) {
    if (value is! int || value < 1 || value > 2147483647) {
      throw FormatException('Invalid $name');
    }
    return value;
  }
}
