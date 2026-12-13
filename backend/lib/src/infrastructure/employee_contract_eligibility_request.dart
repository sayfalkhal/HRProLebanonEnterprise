import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_contract_eligibility_events.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeContractEligibilityRequest {
  EmployeeContractEligibilityRequest(this.store, this.events);

  final Store store;
  final EmployeeContractEligibilityEvents events;
  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/contracts/($directoryUuid)/eligibility-events\$',
    caseSensitive: false,
  );
  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final contract = match.group(3)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.uri.hasQuery) {
        throw const FormatException('Query is not supported');
      }
      if (request.method == 'GET') {
        jsonReply(
          request.response,
          200,
          await events.list(
            actor: actor,
            company: company,
            employee: employee,
            contract: contract,
          ),
        );
        return true;
      }
      if (request.method != 'POST') {
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      }
      final body = await _body(request);
      if (!_keys(body, {'eligibility', 'effective_on'})) {
        throw const FormatException('Invalid contract eligibility event');
      }
      final eligibility = body['eligibility'];
      if (eligibility is! String ||
          !{'eligible', 'ineligible'}.contains(eligibility)) {
        throw const FormatException('Invalid contract eligibility');
      }
      jsonReply(
        request.response,
        201,
        await events.append(
          actor: actor,
          company: company,
          employee: employee,
          contract: contract,
          operation: operationId(request),
          expectedVersion: _expectedVersion(request),
          effectiveOn: _date(body['effective_on']),
          eligibility: eligibility,
        ),
      );
      return true;
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_contract_eligibility'});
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
            {'error': 'invalid_contract_eligibility'},
          );
        default:
          rethrow;
      }
    }
    return true;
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
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Object required');
    }
    return decoded;
  }

  int _expectedVersion(HttpRequest request) {
    final value = request.headers.value('if-match');
    if (value == null || !RegExp(r'^(0|[1-9][0-9]{0,8})$').hasMatch(value)) {
      throw const FormatException('Invalid contract eligibility version');
    }
    final parsed = int.tryParse(value);
    if (parsed == null || parsed > 2147483646) {
      throw const FormatException('Invalid contract eligibility version');
    }
    return parsed;
  }

  String _date(Object? value) {
    if (value is! String || !_datePattern.hasMatch(value)) {
      throw const FormatException('Invalid effective date');
    }
    final parsed = DateTime.tryParse('${value}T00:00:00Z');
    if (parsed == null ||
        '${parsed.year.toString().padLeft(4, '0')}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}' !=
            value) {
      throw const FormatException('Invalid effective date');
    }
    return value;
  }

  bool _keys(Map<String, dynamic> body, Set<String> expected) =>
      body.keys.toSet().length == expected.length &&
      body.keys.every(expected.contains);
}
