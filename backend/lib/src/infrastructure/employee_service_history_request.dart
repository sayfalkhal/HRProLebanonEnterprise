import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_service_history.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeServiceHistoryRequest {
  EmployeeServiceHistoryRequest(this.store, this.serviceHistory);

  final Store store;
  final EmployeeServiceHistory serviceHistory;
  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/service-history(?:/(events))?\$',
    caseSensitive: false,
  );
  static const _eventTypes = {'service_started', 'terminated', 'rehired'};

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final isEventsPath = match.group(3) != null;
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.uri.hasQuery) {
        jsonReply(request.response, 400, {'error': 'invalid_request'});
        return true;
      }
      if (request.method == 'GET' && !isEventsPath) {
        jsonReply(
          request.response,
          200,
          await serviceHistory.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        );
        return true;
      }
      if (request.method == 'POST' && isEventsPath) {
        final body = await _body(request);
        final allowedKeys = {
          'event_type',
          'effective_on',
          'reason',
          'source',
        };
        if (body.keys.any((key) => !allowedKeys.contains(key)) ||
            body.keys.toSet().length != allowedKeys.length ||
            body['event_type'] is! String ||
            body['effective_on'] is! String ||
            body['reason'] is! String ||
            body['source'] is! Map<String, dynamic>) {
          throw const FormatException('Invalid service-history event');
        }
        final eventType = (body['event_type'] as String).trim();
        if (!_eventTypes.contains(eventType)) {
          throw const FormatException('Invalid service-history event type');
        }
        final effectiveOn = _date(body['effective_on'] as String);
        final reason = _text(body['reason'] as String, 'reason', 4000);
        final source = _source(body['source'] as Map<String, dynamic>);
        jsonReply(
          request.response,
          201,
          await serviceHistory.append(
            actor: actor,
            company: company,
            employee: employee,
            operation: operationId(request),
            expectedHistoryVersion: _expectedHistoryVersion(request),
            eventType: eventType,
            effectiveOn: effectiveOn,
            reason: reason,
            source: source,
          ),
        );
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on FormatException {
      jsonReply(
        request.response,
        400,
        {'error': 'invalid_employee_service_history'},
      );
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22P02' || '22007' || '22008':
          jsonReply(
            request.response,
            400,
            {'error': 'invalid_employee_service_history'},
          );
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
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('JSON object required');
    }
    return decoded;
  }

  int _expectedHistoryVersion(HttpRequest request) {
    final value = request.headers.value('if-match');
    if (value == null || !RegExp(r'^(0|[1-9][0-9]{0,8})$').hasMatch(value)) {
      throw const FormatException('Invalid service-history version');
    }
    final parsed = int.tryParse(value);
    if (parsed == null || parsed > 2147483646) {
      throw const FormatException('Invalid service-history version');
    }
    return parsed;
  }

  String _date(String value) {
    final parsed = DateTime.tryParse(value);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
        parsed == null ||
        parsed.year < 1 ||
        parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Invalid effective date');
    }
    return value;
  }

  String _text(String value, String key, int maxLength) {
    final normalized = value.trim();
    if (normalized.isEmpty ||
        normalized.contains('\u0000') ||
        normalized.runes.length > maxLength) {
      throw FormatException('Invalid $key');
    }
    return normalized;
  }

  Map<String, dynamic> _source(Map<String, dynamic> value) {
    if (value.keys.toSet().difference({'kind', 'reference'}).isNotEmpty ||
        value.length != 2 ||
        value['kind'] is! String ||
        value['reference'] is! String) {
      throw const FormatException('Invalid source provenance');
    }
    return {
      'kind': _text(value['kind'] as String, 'source kind', 64),
      'reference': _text(
        value['reference'] as String,
        'source reference',
        1024,
      ),
    };
  }
}
