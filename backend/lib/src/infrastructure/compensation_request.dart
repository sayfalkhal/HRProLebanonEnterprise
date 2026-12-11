import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/compensation.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class CompensationRequest {
  CompensationRequest(this.store, this.compensation);

  final Store store;
  final CompensationData compensation;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/compensation\$',
    caseSensitive: false,
  );
  static final _salaryIncreaseRoute = RegExp(
    r'/v1/companies/(' + directoryUuid + r')/compensation/salary-increases$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final increaseMatch = _salaryIncreaseRoute.matchAsPrefix(request.uri.path);
    if (increaseMatch != null && increaseMatch.end == request.uri.path.length) {
      if (request.method != 'POST') {
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      }
      final token = bearerToken(request);
      final actor = token == null ? null : await store.sessionUser(token);
      if (actor == null) {
        jsonReply(request.response, 401, {'error': 'unauthorized'});
        return true;
      }
      try {
        final body = await _body(request);
        final effectiveFrom = _date(body['effective_from']);
        final percent = body['increase_basis_points'];
        if (percent is! int || percent < 1 || percent > 100000) {
          throw const FormatException('Invalid increase percentage');
        }
        final rawEmployees = body['employees'];
        if (rawEmployees is! List ||
            rawEmployees.isEmpty ||
            rawEmployees.length > 100) {
          throw const FormatException('Invalid employees');
        }
        final employees = <({String employee, int version})>[];
        final uuid = RegExp('^$directoryUuid\$', caseSensitive: false);
        for (final raw in rawEmployees) {
          if (raw is! Map<String, dynamic> ||
              raw['id'] is! String ||
              !uuid.hasMatch(raw['id'] as String) ||
              raw['version'] is! int ||
              (raw['version'] as int) < 1 ||
              (raw['version'] as int) > 2147483647) {
            throw const FormatException('Invalid employee selection');
          }
          employees.add((
            employee: (raw['id'] as String).toLowerCase(),
            version: raw['version'] as int,
          ));
        }
        final result = await compensation.increaseBaseSalary(
          actor: actor,
          company: increaseMatch.group(1)!.toLowerCase(),
          operation: operationId(request),
          effectiveFrom: effectiveFrom,
          increaseBasisPoints: percent,
          employees: employees,
        );
        jsonReply(request.response, 200, {'salary_increase': result});
      } on FormatException {
        jsonReply(request.response, 400, {'error': 'invalid_compensation'});
      } on OperationDenied {
        jsonReply(request.response, 403, {'error': 'forbidden'});
      } on OperationConflict {
        jsonReply(request.response, 409, {'error': 'employee_conflict'});
      } on ServerException catch (error) {
        switch (error.code) {
          case '23505' || 'P0409':
            jsonReply(request.response, 409, {'error': 'employee_conflict'});
          case '23514' || '22023' || '22P02' || '22007' || '22008':
            jsonReply(request.response, 400, {'error': 'invalid_compensation'});
          default:
            rethrow;
        }
      }
      return true;
    }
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
          'history': await compensation.history(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final effectiveFrom = _date(body['effective_from']);
        final salary = parseSalary(body['salary']);
        final created = await compensation.add(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          version: expectedVersion(request),
          effectiveFrom: effectiveFrom,
          salary: salary,
        );
        jsonReply(request.response, 201, {'compensation': created});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {'error': 'invalid_compensation'});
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
    if (int.parse(value.substring(0, 4)) < 1) {
      throw const FormatException('Invalid effective date');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Invalid effective date');
    }
    return value;
  }

  static Map<String, dynamic> parseSalary(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid salary information');
    }
    final basis = value['pay_basis'];
    if (basis is! String || !{'monthly', 'daily', 'hourly'}.contains(basis)) {
      throw const FormatException('Invalid pay basis');
    }
    final transportBasis = value['transport_basis'] ?? 'monthly';
    if (transportBasis is! String ||
        !{
          'monthly',
          'per_workday',
          'per_worked_hour',
        }.contains(transportBasis)) {
      throw const FormatException('Invalid transport allowance basis');
    }
    final foodBasis = value['food_basis'] ?? 'monthly';
    if (foodBasis is! String ||
        !{'monthly', 'per_workday', 'per_worked_hour'}.contains(foodBasis)) {
      throw const FormatException('Invalid food allowance basis');
    }
    final housingBasis = value['housing_basis'] ?? 'monthly';
    if (housingBasis is! String ||
        !{'monthly', 'per_workday', 'per_worked_hour'}.contains(housingBasis)) {
      throw const FormatException('Invalid housing allowance basis');
    }
    final responsibilityBasis = value['responsibility_basis'] ?? 'monthly';
    if (responsibilityBasis is! String ||
        !{
          'monthly',
          'per_workday',
          'per_worked_hour',
        }.contains(responsibilityBasis)) {
      throw const FormatException('Invalid responsibility allowance basis');
    }
    double amount(String key) {
      final raw = value[key] ?? 0;
      if (raw is! num || !raw.isFinite || raw < 0 || raw > 1000000000000) {
        throw FormatException('Invalid $key');
      }
      final cents = (raw * 100).round();
      if ((raw * 100 - cents).abs() > 0.000001) {
        throw FormatException('Invalid precision for $key');
      }
      return cents / 100;
    }

    final baseLbp = amount('base_lbp');
    final baseUsd = amount('base_usd');
    final transportLbp = amount('transport_lbp');
    final transportUsd = amount('transport_usd');
    final foodLbp = amount('food_lbp');
    final foodUsd = amount('food_usd');
    final housingLbp = amount('housing_lbp');
    final housingUsd = amount('housing_usd');
    final responsibilityLbp = amount('responsibility_lbp');
    final responsibilityUsd = amount('responsibility_usd');
    if (baseLbp == 0 && baseUsd == 0) {
      throw const FormatException('A base salary is required');
    }
    return {
      'pay_basis': basis,
      'transport_basis': transportBasis,
      'base_lbp': baseLbp,
      'base_usd': baseUsd,
      'transport_lbp': transportLbp,
      'transport_usd': transportUsd,
      'food_basis': foodBasis,
      'food_lbp': foodLbp,
      'food_usd': foodUsd,
      'housing_basis': housingBasis,
      'housing_lbp': housingLbp,
      'housing_usd': housingUsd,
      'responsibility_basis': responsibilityBasis,
      'responsibility_lbp': responsibilityLbp,
      'responsibility_usd': responsibilityUsd,
    };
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
      throw const FormatException('Invalid compensation request');
    }
    return body;
  }
}
