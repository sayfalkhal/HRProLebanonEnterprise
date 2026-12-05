import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_identity_bindings.dart';
import '../data/store.dart';
import '../security/passwords.dart';
import 'directory_input.dart';

final class EmployeeIdentityBindingRequest {
  EmployeeIdentityBindingRequest(this.store, this.bindings, this.passwords);

  final Store store;
  final EmployeeIdentityBindings bindings;
  final Passwords passwords;

  static final _collection = RegExp(
    '^/v1/companies/($directoryUuid)/identity-bindings$',
    caseSensitive: false,
  );
  static final _employee = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/identity-binding$',
    caseSensitive: false,
  );
  static final _revoke = RegExp(
    '^/v1/companies/($directoryUuid)/identity-bindings/($directoryUuid)/revoke$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final collection = _collection.matchAsPrefix(request.uri.path);
    final employee = _employee.matchAsPrefix(request.uri.path);
    final revoke = _revoke.matchAsPrefix(request.uri.path);
    final route = collection ?? employee ?? revoke;
    if (route == null || route.end != request.uri.path.length) return false;
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.uri.hasQuery) throw const FormatException('Query unsupported');
      if (collection != null && request.method == 'GET') {
        jsonReply(request.response, 200,
          await bindings.list(actor: actor, company: collection.group(1)!.toLowerCase()));
        return true;
      }
      if (employee != null && request.method == 'PUT') {
        final company = employee.group(1)!.toLowerCase();
        final employeeId = employee.group(2)!.toLowerCase();
        final body = await _body(request);
        if (body.keys.toSet().difference({'user_id','password'}).isNotEmpty ||
            body.keys.toSet().length != 2 ||
            body['user_id'] is! String ||
            !RegExp('^$directoryUuid$', caseSensitive: false)
                .hasMatch(body['user_id'] as String) ||
            body['password'] is! String ||
            (body['password'] as String).isEmpty ||
            utf8.encode(body['password'] as String).length > 256) {
          throw const FormatException('Invalid binding request');
        }
        if (!await store.reauthenticate(
          token: token!, userId: actor, password: body['password'] as String,
          passwords: passwords,
        )) {
          jsonReply(request.response, 401, {'error': 'reauthentication_required'});
          return true;
        }
        var replayed = false;
        final result = await bindings.bind(
          actor: actor, company: company, employee: employeeId,
          user: (body['user_id'] as String).toLowerCase(),
          operation: operationId(request), expected: expectedVersion(request),
          onReplay: () => replayed = true,
        );
        jsonReply(request.response, replayed ? 200 : 201, result);
        return true;
      }
      if (revoke != null && request.method == 'POST') {
        final body = await _body(request);
        if (body.keys.toSet().difference({'password'}).isNotEmpty ||
            body.length != 1 || body['password'] is! String ||
            (body['password'] as String).isEmpty ||
            utf8.encode(body['password'] as String).length > 256) {
          throw const FormatException('Invalid revoke request');
        }
        if (!await store.reauthenticate(
          token: token!, userId: actor, password: body['password'] as String,
          passwords: passwords,
        )) {
          jsonReply(request.response, 401, {'error': 'reauthentication_required'});
          return true;
        }
        jsonReply(request.response, 200, await bindings.revoke(
          actor: actor, company: revoke.group(1)!.toLowerCase(),
          binding: revoke.group(2)!.toLowerCase(),
          operation: operationId(request), expected: expectedVersion(request),
        ));
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'identity_binding_conflict'});
    } on IdentityBindingTargetUnavailable {
      jsonReply(request.response, 404, {'error': 'identity_target_unavailable'});
    } on IdentityBindingNotFound {
      jsonReply(request.response, 404, {'error': 'identity_target_unavailable'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_identity_binding'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'identity_binding_conflict'});
        case '23503' || '23514' || '22P02':
          jsonReply(request.response, 400, {'error': 'invalid_identity_binding'});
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
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Binding request too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('JSON object required');
    }
    return decoded;
  }
}
