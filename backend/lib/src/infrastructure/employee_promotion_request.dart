import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_promotions.dart';
import '../data/store.dart';
import 'compensation_request.dart';
import 'directory_input.dart';

final class EmployeePromotionRequest {
  EmployeePromotionRequest(this.store, this.promotions);

  final Store store;
  final EmployeePromotions promotions;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/promotions\u0024',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        jsonReply(request.response, 200, {
          'promotions': await promotions.history(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final rawTitleId = body['job_title_id'];
        String? jobTitleId;
        if (rawTitleId != null && rawTitleId != '') {
          if (rawTitleId is! String ||
              !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(rawTitleId)) {
            throw const FormatException('Invalid managed job title ID');
          }
          jobTitleId = rawTitleId.toLowerCase();
        }
        final newTitle = jobTitleId == null
            ? _text(body['new_title'], max: 120, required: true)
            : body['new_title'] == null
            ? null
            : _text(body['new_title'], max: 120, required: true);
        final salary = body.containsKey('salary')
            ? CompensationRequest.parseSalary(body['salary'])
            : null;
        final created = await promotions.promote(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          version: expectedVersion(request),
          effectiveFrom: _date(body['effective_from']),
          newTitle: newTitle,
          jobTitleId: jobTitleId,
          reason: _text(body['reason'], max: 500),
          salary: salary,
        );
        jsonReply(request.response, 201, {'promotion': created});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_promotion'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_promotion'});
        case '22008':
          jsonReply(request.response, 400, {'error': 'invalid_promotion'});
        default:
          rethrow;
      }
    }
    return true;
  }

  String _date(Object? value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const FormatException('Invalid effective date');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null ||
        parsed.year < 1 ||
        parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Invalid effective date');
    }
    return value;
  }

  String _text(Object? value, {int max = 500, bool required = false}) {
    if (value == null && !required) return '';
    if (value is! String ||
        value.contains('\u0000') ||
        value.runes.length > max ||
        (required && value.trim().isEmpty)) {
      throw const FormatException('Invalid promotion text');
    }
    return value.trim();
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 4096) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Invalid promotion request');
    }
    return body;
  }
}
