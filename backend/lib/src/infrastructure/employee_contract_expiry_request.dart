import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_contract_expiries.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeContractExpiryRequest {
  EmployeeContractExpiryRequest(this.store, this.expiries);

  final Store store;
  final EmployeeContractExpiries expiries;
  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/contract-expiries\$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.firstMatch(request.uri.path);
    if (match == null) return false;
    final company = match.group(1)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        jsonReply(
          request.response,
          200,
          await expiries.list(actor: actor, company: company),
        );
        return true;
      }
      if (request.method == 'PUT') {
        final body = await _body(request);
        final days = body['notice_days'];
        if (days is! int || days < 1 || days > 365) {
          throw const FormatException('Invalid contract expiry notice window');
        }
        final result = await expiries.configure(
          actor: actor,
          company: company,
          operation: operationId(request),
          noticeDays: days,
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_contract'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 4096) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid contract expiry request');
    }
    return decoded;
  }
}
