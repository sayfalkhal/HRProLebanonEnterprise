import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_performance_cycles.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeePerformanceCyclesRequest {
  EmployeePerformanceCyclesRequest(this.store, this.cycles);

  final Store store;
  final EmployeePerformanceCycles cycles;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/performance-cycles'
    '(?:/($directoryUuid)(?:/(subjects|open|close))?)?\$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final cycle = match.group(2)?.toLowerCase();
    final action = match.group(3);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && cycle == null && action == null) {
        final branch = _listBranch(request);
        jsonReply(request.response, 200, await cycles.list(
          actor: actor,
          company: company,
          branch: branch,
        ));
        return true;
      }
      if (request.method == 'POST' && cycle == null && action == null) {
        _noQuery(request);
        final fields = await _createFields(request);
        jsonReply(request.response, 201, await cycles.create(
          actor: actor,
          company: company,
          operation: operationId(request),
          branch: fields['branch_id'] as String?,
          title: fields['title'] as String,
          periodStart: fields['period_start'] as String,
          periodEnd: fields['period_end'] as String,
        ));
        return true;
      }
      if (request.method == 'GET' && cycle != null && action == null) {
        _noQuery(request);
        jsonReply(request.response, 200, await cycles.detail(
          actor: actor,
          company: company,
          cycle: cycle,
        ));
        return true;
      }
      if (request.method == 'POST' && cycle != null && action == 'subjects') {
        _noQuery(request);
        final fields = await _subjectFields(request);
        jsonReply(request.response, 201, await cycles.assignSubject(
          actor: actor,
          company: company,
          cycle: cycle,
          expectedVersion: expectedVersion(request),
          operation: operationId(request),
          employee: fields['employee_id'] as String,
          reviewerUserIds: fields['reviewer_user_ids'] as List<String>,
        ));
        return true;
      }
      if (request.method == 'POST' && cycle != null &&
          (action == 'open' || action == 'close')) {
        _noQuery(request);
        await _emptyBody(request);
        jsonReply(request.response, 200, await cycles.transition(
          actor: actor,
          company: company,
          cycle: cycle,
          expectedVersion: expectedVersion(request),
          operation: operationId(request),
          action: action!,
        ));
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_performance_cycle_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_employee_performance_cycle'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'employee_performance_cycle_conflict'});
        case '23503' || '23514' || '22P02' || '22007' || '22023':
          jsonReply(request.response, 400, {'error': 'invalid_employee_performance_cycle'});
        default:
          rethrow;
      }
    }
    return true;
  }

  String? _listBranch(HttpRequest request) {
    if (request.uri.queryParameters.keys.any((key) => key != 'branch_id') ||
        request.uri.queryParametersAll.values.any((items) => items.length != 1)) {
      throw const FormatException('Invalid performance cycle query');
    }
    final value = request.uri.queryParameters['branch_id'];
    if (value == null) return null;
    if (!_uuid.hasMatch(value)) throw const FormatException('Invalid branch id');
    return value.toLowerCase();
  }

  Future<Map<String, dynamic>> _createFields(HttpRequest request) async {
    final body = await _body(request);
    _exactKeys(body, const {'branch_id','title','period_start','period_end'});
    if (!body.containsKey('branch_id')) {
      throw const FormatException('branch_id is required; use null for company scope');
    }
    final branchValue = body['branch_id'];
    final branch = branchValue == null
        ? null
        : _requiredUuid(branchValue, 'branch_id');
    final titleValue = body['title'];
    if (titleValue is! String || titleValue.trim().isEmpty ||
        titleValue.trim().runes.length > 160 ||
        titleValue.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw const FormatException('Invalid cycle title');
    }
    final start = _date(body['period_start'], 'period_start');
    final end = _date(body['period_end'], 'period_end');
    if (end.compareTo(start) < 0) throw const FormatException('Invalid cycle period');
    return {
      'branch_id': branch,
      'title': titleValue.trim(),
      'period_start': start,
      'period_end': end,
    };
  }

  Future<Map<String, dynamic>> _subjectFields(HttpRequest request) async {
    final body = await _body(request);
    _exactKeys(body, const {'employee_id','reviewer_user_ids'});
    final employee = _requiredUuid(body['employee_id'], 'employee_id');
    final rawReviewers = body['reviewer_user_ids'];
    if (rawReviewers is! List || rawReviewers.isEmpty || rawReviewers.length > 100) {
      throw const FormatException('Invalid reviewer list');
    }
    final reviewers = <String>[];
    for (final raw in rawReviewers) {
      reviewers.add(_requiredUuid(raw, 'reviewer_user_ids[]'));
    }
    if (reviewers.toSet().length != reviewers.length) {
      throw const FormatException('Duplicate reviewer');
    }
    return {'employee_id': employee, 'reviewer_user_ids': reviewers};
  }

  String _requiredUuid(Object? value, String field) {
    if (value is! String || !_uuid.hasMatch(value)) {
      throw FormatException('Invalid $field');
    }
    return value.toLowerCase();
  }

  static final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  String _date(Object? value, String field) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw FormatException('Invalid $field');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw FormatException('Invalid $field');
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('Expected application/json');
    }
    final bytes = await request
        .timeout(const Duration(seconds: 5))
        .fold<List<int>>(<int>[], (all, chunk) => all..addAll(chunk));
    if (bytes.length > 32768) throw const FormatException('Request body too large');
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return decoded;
  }

  Future<void> _emptyBody(HttpRequest request) async {
    final body = await _body(request);
    if (body.isNotEmpty) throw const FormatException('Expected empty object');
  }

  void _exactKeys(Map<String, dynamic> body, Set<String> keys) {
    if (body.keys.any((key) => !keys.contains(key)) ||
        keys.any((key) => !body.containsKey(key))) {
      throw const FormatException('Unexpected request fields');
    }
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query is not supported');
  }
}
