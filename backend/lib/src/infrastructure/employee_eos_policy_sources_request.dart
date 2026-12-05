import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_eos_policy_sources.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeEosPolicySourcesRequest {
  EmployeeEosPolicySourcesRequest(this.store, this.sources);

  final Store store;
  final EmployeeEosPolicySources sources;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/eos/policy-sources\$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.uri.hasQuery) {
        throw const FormatException('Source filters are unsupported.');
      }
      if (request.method == 'GET') {
        jsonReply(request.response, 200,
          await sources.list(actor: actor, company: company));
        return true;
      }
      if (request.method == 'POST') {
        final source = _sourceFields(await _body(request));
        jsonReply(request.response, 201, await sources.append(
          actor: actor,
          company: company,
          operation: operationId(request),
          source: source,
        ));
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'eos_policy_source_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_eos_policy_source'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'eos_policy_source_conflict'});
        case '23514' || '23503' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {'error': 'invalid_eos_policy_source'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _sourceFields(Map<String, dynamic> body) {
    const fields = {
      'source_title','jurisdiction_reference','source_reference',
      'source_published_on','effective_from','effective_to','content_sha256',
    };
    if (body.keys.any((key) => !fields.contains(key))) {
      throw const FormatException('Unexpected source metadata.');
    }
    return {
      'source_title': _text(body['source_title'], 'source_title', 300),
      'jurisdiction_reference': _text(
        body['jurisdiction_reference'], 'jurisdiction_reference', 240),
      'source_reference': _text(body['source_reference'], 'source_reference', 1024),
      'source_published_on': body['source_published_on'] == null
          ? null
          : _date(body['source_published_on'], 'source_published_on'),
      'effective_from': _date(body['effective_from'], 'effective_from'),
      'effective_to': body['effective_to'] == null
          ? null
          : _date(body['effective_to'], 'effective_to'),
      'content_sha256': _digest(body['content_sha256']),
    };
  }

  String? _digest(Object? value) {
    if (value == null) return null;
    if (value is! String || !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(value)) {
      throw const FormatException('Invalid content hash.');
    }
    return value.toLowerCase();
  }

  String _date(Object? value, String name) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw FormatException('Invalid $name.');
    }
    final date = DateTime.tryParse(value);
    if (date == null || date.toIso8601String().substring(0, 10) != value) {
      throw FormatException('Invalid $name.');
    }
    return value;
  }

  String _text(Object? value, String name, int maxLength) {
    if (value is! String || value.trim().isEmpty ||
        value.contains(RegExp(r'[\x00-\x1F\x7F]')) ||
        value.trim().runes.length > maxLength) {
      throw FormatException('Invalid $name.');
    }
    return value.trim();
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Source request is too large.');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Source object is required.');
    }
    return decoded;
  }
}
