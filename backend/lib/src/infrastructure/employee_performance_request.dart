import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_performance.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeePerformanceRequest {
  EmployeePerformanceRequest(this.store, this.performance);

  final Store store;
  final EmployeePerformance performance;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/performance(?:/($directoryUuid)(?:/(history))?)?\$',
    caseSensitive: false,
  );
  static const _periods = {'monthly', 'quarterly', 'annual', 'other'};

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final review = match.group(3)?.toLowerCase();
    final action = match.group(4);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && review == null) {
        jsonReply(request.response, 200, {
          'reviews': await performance.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && review == null) {
        final body = await _body(request);
        final period = body['review_period'];
        if (period is! String || !_periods.contains(period)) {
          throw const FormatException('Invalid review period');
        }
        final starts = _date(body['period_start'], 'period start');
        final ends = _date(body['period_end'], 'period end');
        if (ends.compareTo(starts) < 0) {
          throw const FormatException('Invalid review dates');
        }
        final rating = body['overall_rating'];
        if (rating is! int || rating < 1 || rating > 5) {
          throw const FormatException('Invalid rating');
        }
        final created = await performance.record(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          reviewPeriod: period,
          periodStart: starts,
          periodEnd: ends,
          rating: rating,
          details: _details(body['details']),
        );
        jsonReply(request.response, 201, {'review': created});
        return true;
      }
      if (request.method == 'GET' && review != null && action == 'history') {
        jsonReply(request.response, 200, {
          'history': await performance.history(
            actor: actor,
            company: company,
            employee: employee,
            review: review,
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
            'error': 'invalid_performance_review',
          });
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _details(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid review details');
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
      'summary': field('summary', 2000, required: true),
      'strengths': field('strengths', 2000),
      'development_areas': field('development_areas', 2000),
      'next_goals': field('next_goals', 2000),
      'employee_comments': field('employee_comments', 2000),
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
      throw const FormatException('Invalid review request');
    }
    return body;
  }
}
