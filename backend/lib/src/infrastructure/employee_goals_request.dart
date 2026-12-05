import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_goals.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeGoalsRequest {
  EmployeeGoalsRequest(this.store, this.goals);

  final Store store;
  final EmployeeGoals goals;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/goals(?:/($directoryUuid)(?:/(history|assign|actuals|review|close))?)?\$',
    caseSensitive: false,
  );
  static const _scopes = {'employee','team','branch','company'};
  static final _decimal = RegExp(r'^-?(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,8})?$');

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final goalId = match.group(2)?.toLowerCase();
    final action = match.group(3);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && goalId == null) {
        final query = _listQuery(request);
        jsonReply(request.response, 200, await goals.list(
          actor: actor,
          company: company,
          scopeKind: query['scope_kind'] as String?,
          employee: query['employee_id'] as String?,
          team: query['team_id'] as String?,
          branch: query['branch_id'] as String?,
          periodStart: query['period_start'] as String?,
          periodEnd: query['period_end'] as String?,
          limit: query['limit'] as int,
          offset: query['offset'] as int,
        ));
        return true;
      }
      if (request.method == 'POST' && goalId == null && action == null) {
        _noQuery(request);
        final body = await _body(request);
        final fields = _createFields(body);
        final result = await goals.create(
          actor: actor,
          company: company,
          operation: operationId(request),
          fields: fields,
        );
        jsonReply(request.response, 201, result);
        return true;
      }
      if (request.method == 'GET' && goalId != null && action == null) {
        _noQuery(request);
        jsonReply(request.response, 200,
          await goals.detail(actor: actor, company: company, goal: goalId));
        return true;
      }
      if (request.method == 'GET' && goalId != null && action == 'history') {
        _noQuery(request);
        jsonReply(request.response, 200,
          await goals.history(actor: actor, company: company, goal: goalId));
        return true;
      }
      if (request.method == 'PATCH' && goalId != null && action == null) {
        _noQuery(request);
        final fields = _revisionFields(await _body(request));
        final result = await goals.revise(
          actor: actor,
          company: company,
          goal: goalId,
          version: expectedVersion(request),
          operation: operationId(request),
          fields: fields,
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      if (request.method == 'POST' && goalId != null && action == 'assign') {
        _noQuery(request);
        await _emptyBody(request);
        final result = await goals.assign(
          actor: actor,
          company: company,
          goal: goalId,
          version: expectedVersion(request),
          operation: operationId(request),
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      if (request.method == 'POST' && goalId != null && action == 'actuals') {
        _noQuery(request);
        final fields = _actualFields(await _body(request));
        final result = await goals.submitActual(
          actor: actor,
          company: company,
          goal: goalId,
          version: expectedVersion(request),
          operation: operationId(request),
          revisionVersion: fields['revision_version'] as int,
          effectiveOn: fields['effective_on'] as String,
          actual: fields['actual'] as String,
          sourceReference: fields['source_reference'] as String,
          note: fields['note'] as String,
        );
        jsonReply(request.response, 201, result);
        return true;
      }
      if (request.method == 'POST' && goalId != null && action == 'review') {
        _noQuery(request);
        final fields = _reviewFields(await _body(request));
        final result = await goals.review(
          actor: actor,
          company: company,
          goal: goalId,
          actualId: fields['actual_id'] as String,
          version: expectedVersion(request),
          operation: operationId(request),
          decision: fields['decision'] as String,
          note: fields['note'] as String,
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      if (request.method == 'POST' && goalId != null && action == 'close') {
        _noQuery(request);
        await _emptyBody(request);
        final result = await goals.close(
          actor: actor,
          company: company,
          goal: goalId,
          version: expectedVersion(request),
          operation: operationId(request),
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_goal_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_employee_goal'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'employee_goal_conflict'});
        case '23503' || '23514' || '22P02' || '22007' || '22023':
          jsonReply(request.response, 400, {'error': 'invalid_employee_goal'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _listQuery(HttpRequest request) {
    const allowed = {
      'scope_kind','employee_id','team_id','branch_id',
      'period_start','period_end','limit','offset',
    };
    if (request.uri.queryParameters.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unsupported goal filter.');
    }
    if (request.uri.queryParametersAll.values.any((values) => values.length != 1)) {
      throw const FormatException('Duplicate goal filter.');
    }
    final query = request.uri.queryParameters;
    final scope = query['scope_kind'];
    if (scope != null && !_scopes.contains(scope)) {
      throw const FormatException('Invalid goal scope.');
    }
    String? uuid(String key) {
      final value = query[key];
      if (value == null) return null;
      if (!_isUuid(value)) throw FormatException('Invalid $key.');
      return value.toLowerCase();
    }
    final employee = uuid('employee_id');
    final team = uuid('team_id');
    final branch = uuid('branch_id');
    if ([employee,team,branch].whereType<String>().length > 1) {
      throw const FormatException('Only one goal target can be selected.');
    }
    final start = query['period_start'] == null
        ? null
        : _date(query['period_start'], 'period_start');
    final end = query['period_end'] == null
        ? null
        : _date(query['period_end'], 'period_end');
    if (start != null && end != null && end.compareTo(start) < 0) {
      throw const FormatException('Invalid goal period range.');
    }
    final limit = int.tryParse(query['limit'] ?? '100');
    final offset = int.tryParse(query['offset'] ?? '0');
    if (limit == null || limit < 1 || limit > 200 ||
        offset == null || offset < 0 || offset > 100000) {
      throw const FormatException('Goal paging is out of range.');
    }
    return {
      'scope_kind': scope,
      'employee_id': employee,
      'team_id': team,
      'branch_id': branch,
      'period_start': start,
      'period_end': end,
      'limit': limit,
      'offset': offset,
    };
  }

  Map<String, dynamic> _createFields(Map<String, dynamic> body) {
    const keys = {
      'scope_kind','employee_id','team_id','branch_id','owner_employee_id',
      'participant_employee_ids','title','description','period_start','period_end',
      'effective_from','baseline','target','unit','direction','weight_percent',
    };
    _onlyKeys(body, keys);
    final kind = body['scope_kind'];
    if (kind is! String || !_scopes.contains(kind)) {
      throw const FormatException('Invalid goal scope.');
    }
    final employee = _optionalUuid(body['employee_id'], 'employee_id');
    final team = _optionalUuid(body['team_id'], 'team_id');
    final branch = _optionalUuid(body['branch_id'], 'branch_id');
    final targetCount = [employee,team,branch].whereType<String>().length;
    if ((kind == 'employee' && (employee == null || team != null || branch != null)) ||
        (kind == 'team' && (team == null || employee != null || branch != null)) ||
        (kind == 'branch' && (branch == null || employee != null || team != null)) ||
        (kind == 'company' && targetCount != 0)) {
      throw const FormatException('Goal scope target mismatch.');
    }
    final owner = _uuid(body['owner_employee_id'], 'owner_employee_id');
    if (kind == 'employee' && owner != employee) {
      throw const FormatException('Employee goal owner must be the scoped employee.');
    }
    final participants = _participants(body['participant_employee_ids']);
    final title = _text(body['title'], 'title', 200, required: true);
    final description = _text(body['description'], 'description', 2000);
    final periodStart = _date(body['period_start'], 'period_start');
    final periodEnd = _date(body['period_end'], 'period_end');
    final effectiveFrom = _date(body['effective_from'], 'effective_from');
    if (periodEnd.compareTo(periodStart) < 0 ||
        effectiveFrom.compareTo(periodStart) < 0 ||
        effectiveFrom.compareTo(periodEnd) > 0) {
      throw const FormatException('Invalid goal dates.');
    }
    final baseline = _decimalValue(body['baseline'], 'baseline');
    final target = _decimalValue(body['target'], 'target');
    final unit = _text(body['unit'], 'unit', 32, required: true);
    if (!RegExp(r'^[A-Za-z0-9._%/-]{1,32}$').hasMatch(unit)) {
      throw const FormatException('Invalid goal unit.');
    }
    final direction = body['direction'];
    if (direction is! String ||
        !{'higher_is_better','lower_is_better'}.contains(direction)) {
      throw const FormatException('Invalid goal direction.');
    }
    final weight = _weight(body['weight_percent']);
    return {
      'scope_kind': kind,
      'employee_id': employee,
      'team_id': team,
      'branch_id': branch,
      'owner_employee_id': owner,
      'participant_employee_ids': participants,
      'title': title,
      'description': description,
      'period_start': periodStart,
      'period_end': periodEnd,
      'effective_from': effectiveFrom,
      'baseline': baseline,
      'target': target,
      'unit': unit,
      'direction': direction,
      'weight_percent': weight,
    };
  }

  Map<String, dynamic> _revisionFields(Map<String, dynamic> body) {
    const keys = {
      'scope_kind','employee_id','team_id','branch_id',
      'owner_employee_id','participant_employee_ids','title','description',
      'period_start','period_end','effective_from','baseline','target','unit',
      'direction','weight_percent',
    };
    _onlyKeys(body, keys);
    final scopeKind = body['scope_kind'];
    if (scopeKind is! String || !_scopes.contains(scopeKind)) {
      throw const FormatException('Invalid goal scope.');
    }
    final employee = _optionalUuid(body['employee_id'], 'employee_id');
    final team = _optionalUuid(body['team_id'], 'team_id');
    final branch = _optionalUuid(body['branch_id'], 'branch_id');
    if ((scopeKind == 'employee' &&
            (employee == null || team != null || branch != null)) ||
        (scopeKind == 'team' &&
            (team == null || employee != null || branch != null)) ||
        (scopeKind == 'branch' &&
            (branch == null || employee != null || team != null)) ||
        (scopeKind == 'company' &&
            (employee != null || team != null || branch != null))) {
      throw const FormatException('Goal scope target mismatch.');
    }
    final owner = _uuid(body['owner_employee_id'], 'owner_employee_id');
    final participants = _participants(body['participant_employee_ids']);
    final title = _text(body['title'], 'title', 200, required: true);
    final description = _text(body['description'], 'description', 2000);
    final start = _date(body['period_start'], 'period_start');
    final end = _date(body['period_end'], 'period_end');
    final effective = _date(body['effective_from'], 'effective_from');
    if (end.compareTo(start) < 0 || effective.compareTo(start) < 0 ||
        effective.compareTo(end) > 0) {
      throw const FormatException('Invalid goal dates.');
    }
    final unit = _text(body['unit'], 'unit', 32, required: true);
    if (!RegExp(r'^[A-Za-z0-9._%/-]{1,32}$').hasMatch(unit)) {
      throw const FormatException('Invalid goal unit.');
    }
    final direction = body['direction'];
    if (direction is! String ||
        !{'higher_is_better','lower_is_better'}.contains(direction)) {
      throw const FormatException('Invalid goal direction.');
    }
    return {
      'scope_kind': scopeKind,
      'employee_id': employee,
      'team_id': team,
      'branch_id': branch,
      'owner_employee_id': owner,
      'participant_employee_ids': participants,
      'title': title,
      'description': description,
      'period_start': start,
      'period_end': end,
      'effective_from': effective,
      'baseline': _decimalValue(body['baseline'], 'baseline'),
      'target': _decimalValue(body['target'], 'target'),
      'unit': unit,
      'direction': direction,
      'weight_percent': _weight(body['weight_percent']),
    };
  }

  Map<String, dynamic> _actualFields(Map<String, dynamic> body) {
    const keys = {'revision_version','effective_on','actual','source',
      'source_reference','note'};
    _onlyKeys(body, keys);
    final revisionVersion = body['revision_version'];
    if (revisionVersion is! int || revisionVersion < 1) {
      throw const FormatException('Invalid revision_version.');
    }
    final source = body['source'];
    if (source != 'manual') throw const FormatException('Invalid actual source.');
    return {
      'revision_version': revisionVersion,
      'effective_on': _date(body['effective_on'], 'effective_on'),
      'actual': _decimalValue(body['actual'], 'actual'),
      'source_reference': _text(body['source_reference'], 'source_reference', 240),
      'note': _text(body['note'], 'note', 2000),
    };
  }

  Map<String, dynamic> _reviewFields(Map<String, dynamic> body) {
    const keys = {'actual_id','decision','note'};
    _onlyKeys(body, keys);
    final decision = body['decision'];
    if (decision is! String || !{'approve','reject'}.contains(decision)) {
      throw const FormatException('Invalid review decision.');
    }
    return {
      'actual_id': _uuid(body['actual_id'], 'actual_id'),
      'decision': decision,
      'note': _text(body['note'], 'note', 2000),
    };
  }

  List<String> _participants(Object? value) {
    if (value is! List || value.length > 50) {
      throw const FormatException('Invalid participant_employee_ids.');
    }
    final rows = value.map((item) => _uuid(item, 'participant_employee_id')).toSet();
    if (rows.length != value.length) {
      throw const FormatException('Duplicate goal participants.');
    }
    return rows.toList()..sort();
  }

  String _decimalValue(Object? value, String name) {
    if (value is! String || !_decimal.hasMatch(value)) {
      throw FormatException('Invalid $name.');
    }
    return value;
  }

  String? _weight(Object? value) {
    if (value == null) return null;
    if (value is! String ||
        !RegExp(r'^(?:0|[1-9][0-9]{0,2})(?:\.[0-9]{1,2})?$').hasMatch(value)) {
      throw const FormatException('Invalid weight_percent.');
    }
    final parsed = value;
    if (double.parse(parsed) < 0 || double.parse(parsed) > 100) {
      throw const FormatException('Invalid weight_percent.');
    }
    return parsed;
  }

  String _date(Object? value, String name) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw FormatException('Invalid $name.');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw FormatException('Invalid $name.');
    }
    return value;
  }

  String _text(Object? value, String name, int max, {bool required = false}) {
    final raw = value ?? '';
    if (raw is! String || raw.contains('\u0000') || raw.trim().runes.length > max ||
        (name == 'source_reference' &&
            raw.contains(RegExp(r'[\x00-\x1F\x7F]'))) ||
        (required && raw.trim().isEmpty)) {
      throw FormatException('Invalid $name.');
    }
    return raw.trim();
  }

  String _uuid(Object? value, String name) {
    if (value is! String ||
        !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $name.');
    }
    return value.toLowerCase();
  }

  String? _optionalUuid(Object? value, String name) =>
      value == null ? null : _uuid(value, name);

  bool _isUuid(String value) =>
      RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value);

  void _onlyKeys(Map<String, dynamic> body, Set<String> allowed) {
    if (body.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unexpected goal fields.');
    }
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Goal request is too large.');
      }
      bytes.addAll(chunk);
    });
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Goal object is required.');
    }
    return body;
  }

  Future<void> _emptyBody(HttpRequest request) async {
    var hasBytes = false;
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (chunk.isNotEmpty) hasBytes = true;
    });
    if (hasBytes) throw const FormatException('Body must be empty.');
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query unsupported.');
  }
}
