import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employment_types.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmploymentTypeRequest {
  EmploymentTypeRequest(this.store)
    : employmentTypes = EmploymentTypes(store.pool);

  final Store store;
  final EmploymentTypes employmentTypes;
  static final _catalogRoute = RegExp(
    '/v1/companies/($directoryUuid)/employment-types(?:/($directoryUuid))?',
    caseSensitive: false,
  );
  static final _historyRoute = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/employment-types',
    caseSensitive: false,
  );
  static final _code = RegExp(r'^[A-Z0-9_-]{2,20}$');

  Future<bool> handle(HttpRequest request) async {
    final catalogMatch = _catalogRoute.matchAsPrefix(request.uri.path);
    if (catalogMatch != null && catalogMatch.end == request.uri.path.length) {
      return _handleCatalog(request, catalogMatch);
    }
    final historyMatch = _historyRoute.matchAsPrefix(request.uri.path);
    if (historyMatch != null && historyMatch.end == request.uri.path.length) {
      return _handleHistory(request, historyMatch);
    }
    return false;
  }

  Future<bool> _handleCatalog(
    HttpRequest request,
    RegExpMatch match,
  ) async {
    final company = match.group(1)!.toLowerCase();
    final employmentType = match.group(2)?.toLowerCase();
    final actor = await _actor(request);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && employmentType == null) {
        final result = await employmentTypes.list(actor, company);
        jsonReply(request.response, 200, {
          'employment_types': result.items,
          'can_manage': result.canManage,
        });
        return true;
      }
      final method = request.method;
      if ((employmentType == null && method != 'POST') ||
          (employmentType != null && method != 'PUT' && method != 'DELETE')) {
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      }
      final operation = operationId(request);
      final fields = method == 'DELETE' ? null : await _fields(request);
      final record = employmentType == null
          ? await employmentTypes.create(
              actor: actor,
              company: company,
              operation: operation,
              fields: fields!,
            )
          : await employmentTypes.change(
              actor: actor,
              company: company,
              employmentType: employmentType,
              operation: operation,
              version: expectedVersion(request),
              fields: fields,
            );
      jsonReply(request.response, employmentType == null ? 201 : 200, {
        'employment_type': record,
      });
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_employment_type'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employment_type_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employment_type_conflict'});
        case '23514' || '22023' || '22P02':
          jsonReply(request.response, 400, {'error': 'invalid_employment_type'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<bool> _handleHistory(
    HttpRequest request,
    RegExpMatch match,
  ) async {
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final actor = await _actor(request);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        jsonReply(request.response, 200, {
            'assignments': await employmentTypes.history(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method != 'POST') {
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      }
      final body = await _body(request);
      _expectKeys(body, const {'employment_type_id', 'effective_from'});
      final employmentType = body['employment_type_id'];
      if (employmentType is! String ||
          !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(employmentType)) {
        throw const FormatException('Invalid employment type ID');
      }
      final assignment = await employmentTypes.assign(
        actor: actor,
        company: company,
        employee: employee,
        employmentType: employmentType.toLowerCase(),
        operation: operationId(request),
        version: expectedVersion(request),
        effectiveFrom: _date(body['effective_from']),
      );
      jsonReply(request.response, 201, {'assignment': assignment});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_employment_type_assignment'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_employment_type_assignment'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<String?> _actor(HttpRequest request) async {
    final token = bearerToken(request);
    return token == null ? null : store.sessionUser(token);
  }

  Future<Map<String, String>> _fields(HttpRequest request) async {
    final body = await _body(request);
    _expectKeys(body, const {
      'code',
      'classification',
      'name_ar',
      'name_en',
      'name_fr',
    });
    String text(String key, int max) {
      final value = body[key];
      if (value is! String ||
          value.trim().isEmpty ||
          value.contains('\u0000') ||
          value.runes.length > max) {
        throw FormatException('Invalid $key');
      }
      return value.trim();
    }

    final code = text('code', 20).toUpperCase();
    if (!_code.hasMatch(code)) throw const FormatException('Invalid code');
    final classification = body['classification'];
    const classifications = {
      'full_time',
      'part_time',
      'fixed_term',
      'temporary',
      'contractor',
    };
    if (classification is! String || !classifications.contains(classification)) {
      throw const FormatException('Invalid employment classification');
    }
    return {
      'code': code,
      'classification': classification,
      'name_ar': text('name_ar', 160),
      'name_en': text('name_en', 160),
      'name_fr': text('name_fr', 160),
    };
  }

  void _expectKeys(Map<String, dynamic> body, Set<String> expected) {
    if (body.keys.toSet().difference(expected).isNotEmpty ||
        expected.difference(body.keys.toSet()).isNotEmpty) {
      throw const FormatException('Unexpected request fields');
    }
  }

  String _date(Object? value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const FormatException('Invalid effective date');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Invalid effective date');
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Invalid request');
    }
    return body;
  }
}
