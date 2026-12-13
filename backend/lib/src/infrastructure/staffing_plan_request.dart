import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/staffing_plans.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class StaffingPlanRequest {
  StaffingPlanRequest(this.store, this.staffingPlans);

  final Store store;
  final StaffingPlans staffingPlans;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/staffing-plans(?:/($directoryUuid)(?:/(lines)(?:/($directoryUuid))?|/(archive))?)?\\$',
    caseSensitive: false,
  );
  static final _datePattern = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');
  static final _decimalPattern = RegExp(r'^(?:0|[1-9][0-9]{0,15})(?:\.[0-9]{1,4})?$');

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final plan = match.group(2)?.toLowerCase();
    final lineCollection = match.group(3);
    final line = match.group(4)?.toLowerCase();
    final archiveAction = match.group(5);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }

    try {
      if (request.method == 'GET' && plan == null) {
        final query = _listQuery(request);
        jsonReply(
          request.response,
          200,
          await staffingPlans.list(
            actor: actor,
            company: company,
            periodStart: query['period_start'] as String?,
            periodEnd: query['period_end'] as String?,
            status: query['status'] as String?,
            limit: query['limit'] as int,
            offset: query['offset'] as int,
          ),
        );
        return true;
      }

      if (request.method == 'POST' &&
          plan == null &&
          lineCollection == null &&
          archiveAction == null) {
        _noQuery(request);
        final fields = _periodFields(await _body(request));
        final result = await staffingPlans.create(
          actor: actor,
          company: company,
          operation: operationId(request),
          fields: fields,
        );
        jsonReply(request.response, 201, result);
        return true;
      }

      if (plan != null &&
          lineCollection == null &&
          archiveAction == null &&
          request.method == 'GET') {
        _noQuery(request);
        jsonReply(
          request.response,
          200,
          await staffingPlans.detail(
            actor: actor,
            company: company,
            plan: plan,
          ),
        );
        return true;
      }

      if (plan != null &&
          lineCollection == null &&
          archiveAction == null &&
          request.method == 'PATCH') {
        _noQuery(request);
        final fields = _periodFields(await _body(request));
        final result = await staffingPlans.changePeriod(
          actor: actor,
          company: company,
          plan: plan,
          operation: operationId(request),
          version: expectedVersion(request),
          fields: fields,
        );
        jsonReply(request.response, 200, result);
        return true;
      }

      if (plan != null &&
          archiveAction == 'archive' &&
          lineCollection == null &&
          request.method == 'POST') {
        _noQuery(request);
        await _emptyBody(request);
        final result = await staffingPlans.archive(
          actor: actor,
          company: company,
          plan: plan,
          operation: operationId(request),
          version: expectedVersion(request),
        );
        jsonReply(request.response, 200, result);
        return true;
      }

      if (plan != null &&
          lineCollection == 'lines' &&
          line == null &&
          archiveAction == null &&
          request.method == 'POST') {
        _noQuery(request);
        final fields = _lineFields(await _body(request));
        final result = await staffingPlans.createLine(
          actor: actor,
          company: company,
          plan: plan,
          operation: operationId(request),
          version: expectedVersion(request),
          fields: fields,
        );
        jsonReply(request.response, 201, result);
        return true;
      }

      if (plan != null &&
          lineCollection == 'lines' &&
          line != null &&
          archiveAction == null &&
          request.method == 'PATCH') {
        _noQuery(request);
        final fields = _lineFields(await _body(request));
        final result = await staffingPlans.changeLine(
          actor: actor,
          company: company,
          plan: plan,
          line: line,
          operation: operationId(request),
          version: expectedVersion(request),
          fields: fields,
        );
        jsonReply(request.response, 200, result);
        return true;
      }

      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'staffing_plan_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_staffing_plan'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'staffing_plan_conflict'});
        case '23503' || '23514' || '22P02' || '22007' || '22023':
          jsonReply(request.response, 400, {'error': 'invalid_staffing_plan'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _listQuery(HttpRequest request) {
    const allowed = {
      'period_start',
      'period_end',
      'status',
      'limit',
      'offset',
    };
    if (request.uri.queryParameters.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unsupported staffing-plan filter.');
    }
    if (request.uri.queryParametersAll.values.any(
      (values) => values.length != 1,
    )) {
      throw const FormatException('Duplicate staffing-plan filter.');
    }
    final query = request.uri.queryParameters;
    final start = query['period_start'] == null
        ? null
        : _date(query['period_start'], 'period_start');
    final end = query['period_end'] == null
        ? null
        : _date(query['period_end'], 'period_end');
    if (start != null && end != null && end.compareTo(start) < 0) {
      throw const FormatException('Invalid period range.');
    }
    final status = query['status'];
    if (status != null && !{'draft', 'archived'}.contains(status)) {
      throw const FormatException('Invalid staffing-plan status.');
    }
    final limit = int.tryParse(query['limit'] ?? '100');
    final offset = int.tryParse(query['offset'] ?? '0');
    if (limit == null ||
        limit < 1 ||
        limit > 200 ||
        offset == null ||
        offset < 0 ||
        offset > 100000) {
      throw const FormatException('Staffing-plan paging is out of range.');
    }
    return {
      'period_start': start,
      'period_end': end,
      'status': status,
      'limit': limit,
      'offset': offset,
    };
  }

  Map<String, String> _periodFields(Map<String, dynamic> body) {
    _onlyKeys(body, const {'period_start', 'period_end'});
    final start = _date(body['period_start'], 'period_start');
    final end = _date(body['period_end'], 'period_end');
    if (end.compareTo(start) < 0) {
      throw const FormatException('Invalid period range.');
    }
    return {'period_start': start, 'period_end': end};
  }

  Map<String, dynamic> _lineFields(Map<String, dynamic> body) {
    _onlyKeys(body, const {
      'department_id',
      'job_title_id',
      'planned_headcount',
      'budget_amount',
      'budget_currency',
      'need_note',
    });
    final department = _uuid(body['department_id'], 'department_id');
    final title = _optionalUuid(body['job_title_id'], 'job_title_id');
    final headcount = body['planned_headcount'];
    if (headcount is! int || headcount < 0 || headcount > 2147483647) {
      throw const FormatException('Invalid planned headcount.');
    }
    final amount = body['budget_amount'];
    if (amount is! String ||
        amount.length > 256 ||
        !_decimalPattern.hasMatch(amount)) {
      throw const FormatException('Invalid budget amount.');
    }
    final currency = body['budget_currency'];
    if (currency is! String || !{'USD', 'LBP'}.contains(currency)) {
      throw const FormatException('Invalid budget currency.');
    }
    final note = body['need_note'];
    String? normalizedNote;
    if (note != null) {
      if (note is! String || note.contains('\u0000')) {
        throw const FormatException('Invalid need note.');
      }
      final trimmedNote = note.trim();
      if (trimmedNote.runes.length > 1000) {
        throw const FormatException('Invalid need note.');
      }
      normalizedNote = trimmedNote.isEmpty ? null : trimmedNote;
    }
    return {
      'department_id': department,
      'job_title_id': title,
      'planned_headcount': headcount,
      'budget_amount': amount,
      'budget_currency': currency,
      'need_note': normalizedNote,
    };
  }

  String _date(dynamic raw, String field) {
    if (raw is! String || !_datePattern.hasMatch(raw)) {
      throw FormatException('Invalid $field.');
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != raw) {
      throw FormatException('Invalid $field.');
    }
    return raw;
  }

  String _uuid(dynamic raw, String field) {
    if (raw is! String ||
        !RegExp('^' + directoryUuid + r'$',
                caseSensitive: false)
            .hasMatch(raw)) {
      throw FormatException('Invalid $field.');
    }
    return raw.toLowerCase();
  }

  String? _optionalUuid(dynamic raw, String field) {
    if (raw == null || raw == '') return null;
    return _uuid(raw, field);
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Payload too large.');
      }
      bytes.addAll(chunk);
    });
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid object.');
    }
    return data;
  }

  void _onlyKeys(Map<String, dynamic> body, Set<String> allowed) {
    if (body.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unsupported field.');
    }
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) {
      throw const FormatException('Query parameters are not supported.');
    }
  }

  Future<void> _emptyBody(HttpRequest request) async {
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 1024) {
        throw const FormatException('Unexpected request body.');
      }
      bytes.addAll(chunk);
    });
    if (bytes.isNotEmpty) {
      throw const FormatException('Request body must be empty.');
    }
  }
}
