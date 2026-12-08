import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_training.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeTrainingRequest {
  EmployeeTrainingRequest(this.store, this.training);

  final Store store;
  final EmployeeTraining training;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/training(?:/($directoryUuid)(?:/(status|history))?)?\$',
    caseSensitive: false,
  );
  static final _linkableResultsRoute = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/training/linkable-results\$',
    caseSensitive: false,
  );
  static const _types = {'internal', 'external', 'other'};
  static const _statuses = {'planned', 'in_progress', 'completed', 'cancelled'};

  Future<bool> handle(HttpRequest request) async {
    final linkableResultsMatch =
        _linkableResultsRoute.matchAsPrefix(request.uri.path);
    final match = _route.matchAsPrefix(request.uri.path);
    final routeMatch = linkableResultsMatch ?? match;
    if (routeMatch == null || routeMatch.end != request.uri.path.length) {
      return false;
    }
    final company = routeMatch.group(1)!.toLowerCase();
    final employee = routeMatch.group(2)!.toLowerCase();
    final record = match?.group(3)?.toLowerCase();
    final action = match?.group(4);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (linkableResultsMatch != null) {
        if (request.method != 'GET') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        jsonReply(request.response, 200, {
          'results': await training.linkableResults(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'GET' && record == null) {
        jsonReply(request.response, 200, {
          'training': await training.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && record == null) {
        final body = await _body(request);
        final type = body['training_type'];
        final status = body['status'];
        if (type is! String ||
            !_types.contains(type) ||
            status is! String ||
            !_statuses.contains(status)) {
          throw const FormatException('Invalid training type or status');
        }
        final starts = _date(body['starts_on'], 'start date');
        final ends = _date(body['ends_on'], 'end date');
        if (ends.compareTo(starts) < 0) {
          throw const FormatException('Invalid training dates');
        }
        final hours = body['duration_hours'];
        if (hours is! int || hours < 0 || hours > 10000) {
          throw const FormatException('Invalid duration');
        }
        final sessionResultId = _optionalSessionResultId(
          body['session_result_id'],
        );
        final created = await training.record(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          trainingType: type,
          status: status,
          startsOn: starts,
          endsOn: ends,
          durationHours: hours,
          sessionResultId: sessionResultId,
          details: _details(body['details']),
        );
        jsonReply(request.response, 201, {'training': created});
        return true;
      }
      if (request.method == 'PATCH' && record != null && action == 'status') {
        final body = await _body(request);
        final status = body['status'];
        final note = body['note'] ?? '';
        if (status is! String ||
            !{'in_progress', 'completed', 'cancelled'}.contains(status) ||
            note is! String ||
            note.trim().runes.length > 1000) {
          throw const FormatException('Invalid training status');
        }
        final changed = await training.setStatus(
          actor: actor,
          company: company,
          employee: employee,
          training: record,
          operation: operationId(request),
          version: expectedVersion(request),
          status: status,
          note: note.trim(),
        );
        jsonReply(request.response, 200, {'training': changed});
        return true;
      }
      if (request.method == 'GET' && record != null && action == 'history') {
        jsonReply(request.response, 200, {
          'history': await training.history(
            actor: actor,
            company: company,
            employee: employee,
            training: record,
          ),
        });
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {
            'error': 'invalid_training_record',
          });
        default:
          rethrow;
      }
    }
    return true;
  }

  String? _optionalSessionResultId(Object? value) {
    if (value == null) return null;
    if (value is! String ||
        !RegExp('^$directoryUuid\$', caseSensitive: false).hasMatch(value)) {
      throw const FormatException('Invalid session result ID');
    }
    return value.toLowerCase();
  }

  Map<String, dynamic> _details(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid training details');
    }
    String field(String key, int max, {bool required = false}) {
      final raw = value[key] ?? '';
      if (raw is! String ||
          raw.trim().runes.length > max ||
          (required && raw.trim().isEmpty)) {
        throw FormatException('Invalid $key');
      }
      return raw.trim();
    }

    return {
      'course_name': field('course_name', 160, required: true),
      'provider': field('provider', 160),
      'instructor': field('instructor', 160),
      'certificate_reference': field('certificate_reference', 120),
      'result': field('result', 1000),
      'note': field('note', 1000),
    };
  }

  String _date(Object? value, String name) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw FormatException('Invalid $name');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw FormatException('Invalid $name');
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Invalid training request');
    }
    return body;
  }
}
