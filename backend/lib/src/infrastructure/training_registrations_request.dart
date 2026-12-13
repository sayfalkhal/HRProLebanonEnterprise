import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/store.dart';
import '../data/training_registrations.dart';
import 'directory_input.dart';

final class TrainingRegistrationsRequest {
  TrainingRegistrationsRequest(this.store, this.registrations);

  final Store store;
  final TrainingRegistrations registrations;

  static final _listRoute = RegExp(
    '^/v1/companies/($directoryUuid)/training/sessions/($directoryUuid)/registrations$',
    caseSensitive: false,
  );
  static final _updateRoute = RegExp(
    '^/v1/companies/($directoryUuid)/training/registrations/($directoryUuid)$',
    caseSensitive: false,
  );
  static const _createStatuses = {'invited', 'registered'};
  static const _updateStatuses = {
    'invited', 'registered', 'confirmed', 'cancelled', 'waitlisted',
  };

  Future<bool> handle(HttpRequest request) async {
    final listMatch = _listRoute.matchAsPrefix(request.uri.path);
    final updateMatch = _updateRoute.matchAsPrefix(request.uri.path);
    if ((listMatch == null || listMatch.end != request.uri.path.length) &&
        (updateMatch == null || updateMatch.end != request.uri.path.length)) {
      return false;
    }
    final match = listMatch ?? updateMatch!;
    final company = match.group(1)!.toLowerCase();
    final listRoute = listMatch != null;
    final session = listRoute ? match.group(2)!.toLowerCase() : null;
    final registration = listRoute ? null : match.group(2)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && listRoute) {
        _noQuery(request);
        jsonReply(
          request.response,
          200,
          await registrations.list(
            actor: actor,
            company: company,
            session: session!,
          ),
        );
        return true;
      }
      if (request.method == 'POST' && listRoute) {
        _noQuery(request);
        final body = await _body(request);
        _keys(body, const {'employee_id', 'status'});
        final status = _enum(body['status'], _createStatuses, 'status');
        jsonReply(
          request.response,
          201,
          await registrations.create(
            actor: actor,
            company: company,
            session: session!,
            employee: _uuid(body['employee_id'], 'employee_id'),
            status: status,
            operation: operationId(request),
          ),
        );
        return true;
      }
      if (request.method == 'PATCH' && !listRoute) {
        _noQuery(request);
        final body = await _body(request);
        _keys(body, const {'status'});
        jsonReply(
          request.response,
          200,
          await registrations.update(
            actor: actor,
            company: company,
            registration: registration!,
            version: expectedVersion(request),
            status: _enum(body['status'], _updateStatuses, 'status'),
            operation: operationId(request),
          ),
        );
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'training_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_training_request'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case '23505' || 'P0409' || '55P03':
          jsonReply(request.response, 409, {'error': 'training_conflict'});
        case '23503' || '23514' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_training_request'});
        default:
          rethrow;
      }
    }
    return true;
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query not supported');
  }

  void _keys(Map<String, dynamic> body, Set<String> allowed) {
    if (body.keys.toSet().difference(allowed).isNotEmpty ||
        body.keys.toSet().length != allowed.length ||
        !body.keys.toSet().containsAll(allowed)) {
      throw const FormatException('Training registration fields are incomplete');
    }
  }

  String _uuid(Object? value, String key) {
    if (value is! String ||
        !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value.toLowerCase();
  }

  String _enum(Object? value, Set<String> allowed, String key) {
    if (value is! String || !allowed.contains(value)) {
      throw FormatException('Invalid $key');
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid training registration request');
    }
    return value;
  }
}
