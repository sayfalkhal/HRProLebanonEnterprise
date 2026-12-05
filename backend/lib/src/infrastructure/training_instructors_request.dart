import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/store.dart';
import '../data/training_instructors.dart';
import 'directory_input.dart';

final class TrainingInstructorsRequest {
  TrainingInstructorsRequest(this.store, this.instructors);

  final Store store;
  final TrainingInstructors instructors;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/training/instructors'
        '(?:/($directoryUuid))?',
    caseSensitive: false,
  );
  static const _statuses = {'active', 'archived'};

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final id = match.group(2)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && id == null) {
        final query = request.uri.queryParametersAll;
        if (query.keys.any((key) => key != 'provider_id') ||
            (query['provider_id']?.length ?? 0) > 1) {
          throw const FormatException('Invalid instructor query');
        }
        final provider = _queryProvider(query['provider_id']?.single);
        final rows = await instructors.list(
          actor: actor,
          company: company,
          provider: provider,
        );
        jsonReply(request.response, 200, {
          'instructors': rows,
          'capabilities': await instructors.capabilities(
            actor: actor,
            company: company,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && id == null) {
        final body = await _body(request);
        _keys(body);
        final instructor = await instructors.create(
          actor: actor,
          company: company,
          operation: operationId(request),
          provider: _bodyProvider(body),
          nameAr: _text(body, 'name_ar', 160),
          nameEn: _text(body, 'name_en', 160),
          nameFr: _text(body, 'name_fr', 160),
          status: _status(body),
        );
        jsonReply(request.response, 201, {'instructor': instructor});
        return true;
      }
      if (request.method == 'PATCH' && id != null) {
        final body = await _body(request);
        _keys(body);
        final instructor = await instructors.update(
          actor: actor,
          company: company,
          instructor: id,
          operation: operationId(request),
          version: expectedVersion(request),
          provider: _bodyProvider(body),
          nameAr: _text(body, 'name_ar', 160),
          nameEn: _text(body, 'name_en', 160),
          nameFr: _text(body, 'name_fr', 160),
          status: _status(body),
        );
        jsonReply(request.response, 200, {'instructor': instructor});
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
        case '23503' || '23505' || '23514' || '22023' || '22P02':
          jsonReply(request.response, 400, {
            'error': 'invalid_training_request',
          });
        case 'P0409' || '55P03':
          jsonReply(request.response, 409, {'error': 'training_conflict'});
        default:
          rethrow;
      }
    }
    return true;
  }

  void _keys(Map<String, dynamic> body) {
    const allowed = {
      'provider_id', 'name_ar', 'name_en', 'name_fr', 'status',
    };
    if (body.keys.toSet().difference(allowed).isNotEmpty ||
        !body.keys.toSet().containsAll(allowed)) {
      throw const FormatException('Invalid instructor fields');
    }
  }

  String? _queryProvider(String? value) {
    if (value == null) return null;
    final normalized = value.toLowerCase();
    if (!RegExp('^$directoryUuid$', caseSensitive: false)
        .hasMatch(normalized)) {
      throw const FormatException('Invalid provider ID');
    }
    return normalized;
  }

  String? _bodyProvider(Map<String, dynamic> body) {
    final value = body['provider_id'];
    if (value == null) return null;
    if (value is! String || value.contains('\u0000') || value.trim().isEmpty) {
      throw const FormatException('Invalid provider ID');
    }
    return _queryProvider(value.trim());
  }

  String _status(Map<String, dynamic> body) {
    final status = _text(body, 'status', 16);
    if (!_statuses.contains(status)) {
      throw const FormatException('Invalid instructor status');
    }
    return status;
  }

  String _text(Map<String, dynamic> body, String key, int max) {
    final value = body[key];
    if (value is! String ||
        value.contains('\u0000') ||
        value.trim().isEmpty ||
        value.trim().runes.length > max) {
      throw FormatException('Invalid $key');
    }
    return value.trim();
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
      throw const FormatException('Invalid instructor request');
    }
    return value;
  }
}
