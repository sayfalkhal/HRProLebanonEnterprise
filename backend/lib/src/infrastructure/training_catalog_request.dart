import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/store.dart';
import '../data/training_catalog.dart';
import 'directory_input.dart';

final class TrainingCatalogRequest {
  TrainingCatalogRequest(this.store, this.catalog);

  final Store store;
  final TrainingCatalog catalog;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/training/(providers|courses)(?:/($directoryUuid)(?:/(type))?)?',
    caseSensitive: false,
  );
  static const _providerStatuses = {'active', 'archived'};
  static const _courseStatuses = {'draft', 'active', 'archived'};
  static const _trainingTypes = {'internal', 'external', 'other'};

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final resource = match.group(2)!.toLowerCase();
    final id = match.group(3)?.toLowerCase();
    final action = match.group(4)?.toLowerCase();
    if (action != null && resource != 'courses') return false;
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && id == null) {
        final rows = resource == 'providers'
            ? await catalog.providers(actor: actor, company: company)
            : await catalog.courses(actor: actor, company: company);
        jsonReply(request.response, 200, {
          resource: rows,
          'capabilities': await catalog.capabilities(
            actor: actor,
            company: company,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && id == null) {
        final body = await _body(request);
        final operation = operationId(request);
        if (resource == 'providers') {
          _keys(body, const {'name_ar', 'name_en', 'name_fr', 'status'});
          final status = _text(body, 'status', 16);
          if (!_providerStatuses.contains(status)) {
            throw const FormatException('Invalid provider status');
          }
          final provider = await catalog.createProvider(
            actor: actor,
            company: company,
            operation: operation,
            nameAr: _text(body, 'name_ar', 160),
            nameEn: _text(body, 'name_en', 160),
            nameFr: _text(body, 'name_fr', 160),
            status: status,
          );
          jsonReply(request.response, 201, {'provider': provider});
          return true;
        }
        _keys(body, const {
          'provider_id', 'code', 'name_ar', 'name_en', 'name_fr',
          'description_ar', 'description_en', 'description_fr', 'status',
          'training_type',
        });
        final status = _text(body, 'status', 16);
        if (!_courseStatuses.contains(status)) {
          throw const FormatException('Invalid course status');
        }
        final course = await catalog.createCourse(
          actor: actor,
          company: company,
          operation: operation,
          provider: _optionalUuid(body, 'provider_id'),
          code: _optionalText(body, 'code', 32)?.toUpperCase(),
          nameAr: _text(body, 'name_ar', 200),
          nameEn: _text(body, 'name_en', 200),
          nameFr: _text(body, 'name_fr', 200),
          descriptionAr: _optionalText(body, 'description_ar', 4000),
          descriptionEn: _optionalText(body, 'description_en', 4000),
          descriptionFr: _optionalText(body, 'description_fr', 4000),
          status: status,
          trainingType: _trainingType(body),
        );
        jsonReply(request.response, 201, {'course': course});
        return true;
      }
      if (request.method == 'PATCH' && resource == 'courses' &&
          id != null && action == 'type') {
        if (request.uri.hasQuery) throw const FormatException('Unknown course query');
        final body = await _body(request);
        _keys(body, const {'training_type'});
        final course = await catalog.setCourseTypeOnce(
          actor: actor,
          company: company,
          course: id,
          operation: operationId(request),
          version: expectedVersion(request),
          trainingType: _trainingType(body),
        );
        jsonReply(request.response, 200, {'course': course});
        return true;
      }
      if (request.method == 'PATCH' && resource == 'providers' && id != null) {
        final body = await _body(request);
        _keys(body, const {'name_ar', 'name_en', 'name_fr', 'status'});
        final status = _text(body, 'status', 16);
        if (!_providerStatuses.contains(status)) {
          throw const FormatException('Invalid provider status');
        }
        final provider = await catalog.updateProvider(
          actor: actor,
          company: company,
          provider: id,
          operation: operationId(request),
          version: expectedVersion(request),
          nameAr: _text(body, 'name_ar', 160),
          nameEn: _text(body, 'name_en', 160),
          nameFr: _text(body, 'name_fr', 160),
          status: status,
        );
        jsonReply(request.response, 200, {'provider': provider});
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
        case 'P0409':
          jsonReply(request.response, 409, {'error': 'training_conflict'});
        case '23503' || '23505' || '23514' || '22023' || '22P02':
          jsonReply(request.response, 400, {'error': 'invalid_training_request'});
        default:
          rethrow;
      }
    }
    return true;
  }

  void _keys(Map<String, dynamic> body, Set<String> allowed) {
    if (body.keys.toSet().difference(allowed).isNotEmpty) {
      throw const FormatException('Unknown training field');
    }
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

  String _trainingType(Map<String, dynamic> body) {
    final value = _text(body, 'training_type', 16);
    if (!_trainingTypes.contains(value)) {
      throw const FormatException('Invalid training type');
    }
    return value;
  }

  String? _optionalText(Map<String, dynamic> body, String key, int max) {
    if (!body.containsKey(key) || body[key] == null) return null;
    final value = body[key];
    if (value is! String ||
        value.contains('\u0000') ||
        value.trim().runes.length > max) {
      throw FormatException('Invalid $key');
    }
    return value.trim();
  }

  String? _optionalUuid(Map<String, dynamic> body, String key) {
    final value = _optionalText(body, key, 36)?.toLowerCase();
    if (value != null && !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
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
      throw const FormatException('Invalid training request');
    }
    return value;
  }
}
