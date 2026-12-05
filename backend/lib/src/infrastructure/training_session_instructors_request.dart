import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/store.dart';
import '../data/training_session_instructors.dart';
import 'directory_input.dart';

final class TrainingSessionInstructorsRequest {
  TrainingSessionInstructorsRequest(this.store, this.assignments);

  final Store store;
  final TrainingSessionInstructors assignments;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/training/sessions/($directoryUuid)/instructors$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final session = match.group(2)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }

    try {
      if (request.method == 'GET') {
        _noQuery(request);
        jsonReply(
          request.response,
          200,
          await assignments.list(
            actor: actor,
            company: company,
            session: session,
          ),
        );
        return true;
      }
      if (request.method == 'POST') {
        _noQuery(request);
        final body = await _body(request);
        if (body.keys.toSet().difference(const {'instructor_id'}).isNotEmpty ||
            body.keys.toSet().length != 1 ||
            !body.containsKey('instructor_id')) {
          throw const FormatException('Expected only instructor_id');
        }
        final result = await assignments.assign(
          actor: actor,
          company: company,
          session: session,
          instructor: _uuid(body['instructor_id']),
          operation: operationId(request),
        );
        jsonReply(request.response, 201, result);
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
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'training_conflict'});
        case '23503' || '23514' || '22P02':
          jsonReply(request.response, 400, {'error': 'invalid_training_request'});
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
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Expected an object');
    }
    return value;
  }

  String _uuid(Object? value) {
    if (value is! String ||
        !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw const FormatException('Invalid instructor_id');
    }
    return value.toLowerCase();
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query unsupported');
  }
}
