import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_disciplinary.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeDisciplinaryRequest {
  EmployeeDisciplinaryRequest(this.store, this.disciplinary);

  final Store store;
  final EmployeeDisciplinary disciplinary;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/disciplinary(?:/($directoryUuid)(?:/(status|history))?)?\$',
    caseSensitive: false,
  );
  static const _types = {'conduct', 'attendance', 'safety', 'policy', 'other'};

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final record = match.group(3)?.toLowerCase();
    final action = match.group(4);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && record == null) {
        jsonReply(request.response, 200, {
          'records': await disciplinary.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && record == null) {
        final body = await _body(request);
        final type = body['record_type'];
        if (type is! String || !_types.contains(type)) {
          throw const FormatException('Invalid record type');
        }
        final recordedOn = _date(body['recorded_on'], 'record date');
        final followUp =
            body['follow_up_on'] == null || body['follow_up_on'] == ''
            ? null
            : _date(body['follow_up_on'], 'follow-up date');
        if (followUp != null && followUp.compareTo(recordedOn) < 0) {
          throw const FormatException('Invalid follow-up date');
        }
        final created = await disciplinary.record(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          recordType: type,
          recordedOn: recordedOn,
          followUpOn: followUp,
          details: _details(body['details']),
        );
        jsonReply(request.response, 201, {'record': created});
        return true;
      }
      if (request.method == 'PATCH' && record != null && action == 'status') {
        final body = await _body(request);
        final status = body['status'];
        final note = body['note'] ?? '';
        if (status != 'closed' ||
            note is! String ||
            note.trim().runes.length > 1000) {
          throw const FormatException('Invalid record status');
        }
        final closed = await disciplinary.close(
          actor: actor,
          company: company,
          employee: employee,
          record: record,
          operation: operationId(request),
          version: expectedVersion(request),
          note: note.trim(),
        );
        jsonReply(request.response, 200, {'record': closed});
        return true;
      }
      if (request.method == 'GET' && record != null && action == 'history') {
        jsonReply(request.response, 200, {
          'history': await disciplinary.history(
            actor: actor,
            company: company,
            employee: employee,
            record: record,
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
            'error': 'invalid_disciplinary_record',
          });
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _details(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid record details');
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
      'summary': field('summary', 3000, required: true),
      'employee_response': field('employee_response', 3000),
      'management_notes': field('management_notes', 3000),
      'action_recorded': field('action_recorded', 2000),
      'case_reference': field('case_reference', 120),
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
      throw const FormatException('Invalid disciplinary record request');
    }
    return body;
  }
}
