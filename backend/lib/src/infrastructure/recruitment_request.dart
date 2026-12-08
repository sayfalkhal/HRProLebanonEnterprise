import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/recruitment_requests.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class RecruitmentRequest {
  RecruitmentRequest(this.store, this.requests);

  final Store store;
  final RecruitmentRequests requests;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/recruitment/requests'
    '(?:/($directoryUuid)(?:/(submit|decision|close|cancel))?)?$',
    caseSensitive: false,
  );
  static final _policyRoute = RegExp(
    '^/v1/companies/($directoryUuid)/recruitment/approval-policy$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final policy = _policyRoute.matchAsPrefix(request.uri.path);
    final match = _route.matchAsPrefix(request.uri.path);
    if ((policy == null || policy.end != request.uri.path.length) &&
        (match == null || match.end != request.uri.path.length)) {
      return false;
    }
    final company = (policy?.group(1) ?? match!.group(1)!).toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (policy != null) {
        _noQuery(request);
        if (request.method == 'GET') {
          jsonReply(request.response, 200, await requests.approvalPolicy(
            actor: actor, company: company,
          ));
          return true;
        }
        if (request.method == 'PUT') {
          final body = _policyFields(await _body(request));
          final result = await requests.setApprovalPolicy(
            actor: actor,
            company: company,
            version: _policyVersion(request),
            operation: operationId(request),
            insertedLevels: body,
          );
          jsonReply(request.response, 200, result);
          return true;
        }
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      }

      final id = match!.group(2)?.toLowerCase();
      final action = match.group(3)?.toLowerCase();
      if (id == null && action == null && request.method == 'GET') {
        final query = _listQuery(request);
        jsonReply(request.response, 200, await requests.list(
          actor: actor,
          company: company,
          status: query['status'] as String?,
          limit: query['limit'] as int,
          offset: query['offset'] as int,
        ));
        return true;
      }
      if (id == null && action == null && request.method == 'POST') {
        _noQuery(request);
        final fields = _createFields(await _body(request));
        jsonReply(request.response, 201, await requests.create(
          actor: actor,
          company: company,
          operation: operationId(request),
          fields: fields,
        ));
        return true;
      }
      if (id != null && action == null && request.method == 'GET') {
        _noQuery(request);
        jsonReply(request.response, 200, await requests.detail(
          actor: actor, company: company, request: id,
        ));
        return true;
      }
      if (id != null && action == null && request.method == 'PATCH') {
        _noQuery(request);
        final fields = _editFields(await _body(request));
        jsonReply(request.response, 200, await requests.updateDraft(
          actor: actor,
          company: company,
          request: id,
          version: expectedVersion(request),
          operation: operationId(request),
          fields: fields,
        ));
        return true;
      }
      if (id != null && action == 'submit' && request.method == 'POST') {
        _noQuery(request);
        await _emptyBody(request);
        jsonReply(request.response, 200, await requests.submit(
          actor: actor,
          company: company,
          request: id,
          version: expectedVersion(request),
          operation: operationId(request),
        ));
        return true;
      }
      if (id != null && action == 'decision' && request.method == 'POST') {
        _noQuery(request);
        final fields = _decisionFields(await _body(request));
        jsonReply(request.response, 200, await requests.decide(
          actor: actor,
          company: company,
          request: id,
          version: expectedVersion(request),
          operation: operationId(request),
          decision: fields['decision'] as String,
          reason: fields['reason'] as String,
          approveHeadcountException:
              fields['approve_headcount_exception'] as bool,
          approveBudgetException: fields['approve_budget_exception'] as bool,
        ));
        return true;
      }
      if (id != null &&
          (action == 'close' || action == 'cancel') &&
          request.method == 'POST') {
        _noQuery(request);
        final fields = _reasonFields(await _body(request));
        jsonReply(request.response, 200, await requests.closeOrCancel(
          actor: actor,
          company: company,
          request: id,
          version: expectedVersion(request),
          operation: operationId(request),
          action: action!,
          reason: fields['reason'] as String,
        ));
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on RecruitmentRequestCloseBlocked {
      jsonReply(request.response, 409, {
        'error': 'recruitment_request_close_blocked_by_open_assignment',
      });
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'recruitment_request_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_recruitment_request'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'recruitment_request_conflict'});
        case '23503' || '23514' || '22P02' || '22007' || '22023' || '22003':
          jsonReply(request.response, 400, {'error': 'invalid_recruitment_request'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _createFields(Map<String, dynamic> body) {
    const keys = {
      'department_id','staffing_plan_line_id','job_title_id',
      'requested_headcount','reason',
      'budget_amount','budget_currency','budget_allocation_ranges',
      'headcount_exception_requested',
      'headcount_exception_reason','budget_exception_requested',
      'budget_exception_reason',
    };
    _onlyKeys(body, keys);
    final headcount = body['requested_headcount'];
    if (headcount is! int || headcount < 1) {
      throw const FormatException('Invalid requested_headcount.');
    }
    final budget = _amount(body['budget_amount']);
    final currency = _currency(body['budget_currency']);
    if ((budget == null) != (currency == null)) {
      throw const FormatException('Budget amount and currency must be supplied together.');
    }
    final allocations = _budgetAllocationRanges(
      body['budget_allocation_ranges'],headcount,budget,
    );
    final headcountException =
        _boolean(body['headcount_exception_requested'], 'headcount_exception_requested');
    final budgetException =
        _boolean(body['budget_exception_requested'], 'budget_exception_requested');
    if (budgetException && budget == null) {
      throw const FormatException('Budget exception requires a budget amount.');
    }
    final headcountReason = _text(
      body['headcount_exception_reason'],'headcount_exception_reason',2000,
      required: headcountException,
    );
    final budgetReason = _text(
      body['budget_exception_reason'],'budget_exception_reason',2000,
      required: budgetException,
    );
    if (!headcountException && headcountReason.isNotEmpty ||
        !budgetException && budgetReason.isNotEmpty) {
      throw const FormatException('Exception reason requires its exception request.');
    }
    return {
      'department_id': _uuid(body['department_id'], 'department_id'),
      'staffing_plan_line_id':
          _uuid(body['staffing_plan_line_id'], 'staffing_plan_line_id'),
      'job_title_id': _optionalUuid(body['job_title_id'], 'job_title_id'),
      'requested_headcount': headcount,
      'reason': _text(body['reason'], 'reason', 2000, required: true),
      'budget_amount': budget,
      'budget_currency': currency,
      'budget_allocation_ranges': allocations,
      'headcount_exception_requested': headcountException,
      'headcount_exception_reason': headcountException ? headcountReason : null,
      'budget_exception_requested': budgetException,
      'budget_exception_reason': budgetException ? budgetReason : null,
    };
  }

  Map<String, dynamic> _editFields(Map<String, dynamic> body) {
    const keys = {
      'job_title_id','requested_headcount','reason','budget_amount',
      'budget_currency','budget_allocation_ranges',
      'headcount_exception_requested',
      'headcount_exception_reason','budget_exception_requested',
      'budget_exception_reason',
    };
    _onlyKeys(body, keys);
    final headcount = body['requested_headcount'];
    if (headcount is! int || headcount < 1) {
      throw const FormatException('Invalid requested_headcount.');
    }
    final budget = _amount(body['budget_amount']);
    final currency = _currency(body['budget_currency']);
    if ((budget == null) != (currency == null)) {
      throw const FormatException('Budget amount and currency must be supplied together.');
    }
    final allocations = _budgetAllocationRanges(
      body['budget_allocation_ranges'],headcount,budget,
    );
    final headcountException =
        _boolean(body['headcount_exception_requested'], 'headcount_exception_requested');
    final budgetException =
        _boolean(body['budget_exception_requested'], 'budget_exception_requested');
    if (budgetException && budget == null) {
      throw const FormatException('Budget exception requires a budget amount.');
    }
    final headcountReason = _text(
      body['headcount_exception_reason'],'headcount_exception_reason',2000,
      required: headcountException,
    );
    final budgetReason = _text(
      body['budget_exception_reason'],'budget_exception_reason',2000,
      required: budgetException,
    );
    if (!headcountException && headcountReason.isNotEmpty ||
        !budgetException && budgetReason.isNotEmpty) {
      throw const FormatException('Exception reason requires its exception request.');
    }
    return {
      'job_title_id': _optionalUuid(body['job_title_id'], 'job_title_id'),
      'requested_headcount': headcount,
      'reason': _text(body['reason'], 'reason', 2000, required: true),
      'budget_amount': budget,
      'budget_currency': currency,
      'budget_allocation_ranges': allocations,
      'headcount_exception_requested': headcountException,
      'headcount_exception_reason': headcountException ? headcountReason : null,
      'budget_exception_requested': budgetException,
      'budget_exception_reason': budgetException ? budgetReason : null,
    };
  }

  List<Map<String, dynamic>> _budgetAllocationRanges(
    Object? value,int headcount,String? total,
  ) {
    if (total == null) {
      if (value == null || value is List && value.isEmpty) return const [];
      throw const FormatException('Budget allocation ranges require a total budget.');
    }
    if (value is! List || value.isEmpty) {
      throw const FormatException('Explicit per-seat budget allocations are required.');
    }
    final ranges = <Map<String, dynamic>>[];
    final amounts = <String>[];
    for (final item in value) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Invalid budget allocation range.');
      }
      _onlyKeys(item, const {
        'first_seat_ordinal','last_seat_ordinal','amount_per_seat',
      });
      final first = item['first_seat_ordinal'];
      final last = item['last_seat_ordinal'];
      final amount = _amount(item['amount_per_seat']);
      if (first is! int || last is! int || first < 1 ||
          last < first || last > headcount || amount == null) {
        throw const FormatException('Invalid budget allocation range.');
      }
      ranges.add({
        'first_seat_ordinal': first,
        'last_seat_ordinal': last,
        'amount_per_seat': amount,
      });
      amounts.add(amount);
    }
    ranges.sort((a,b) =>
      (a['first_seat_ordinal'] as int).compareTo(b['first_seat_ordinal'] as int));
    var nextOrdinal = 1;
    for (final range in ranges) {
      final first = range['first_seat_ordinal'] as int;
      final last = range['last_seat_ordinal'] as int;
      if (first != nextOrdinal) {
        throw const FormatException('Budget allocation ranges must cover every seat once.');
      }
      nextOrdinal = last + 1;
    }
    if (nextOrdinal != headcount + 1) {
      throw const FormatException('Budget allocation ranges must cover every seat once.');
    }
    final scale = [
      _decimalScale(total),
      for (final amount in amounts) _decimalScale(amount),
    ].reduce((a,b) => a > b ? a : b);
    BigInt scaled(String amount) {
      final parts = amount.split('.');
      final fraction = parts.length == 1 ? '' : parts[1];
      final padded = fraction + List.filled(scale-fraction.length,'0').join();
      return BigInt.parse(parts[0]) * BigInt.from(10).pow(scale) +
          BigInt.parse(padded.isEmpty ? '0' : padded);
    }
    var allocated = BigInt.zero;
    for (final range in ranges) {
      final first = range['first_seat_ordinal'] as int;
      final last = range['last_seat_ordinal'] as int;
      final amount = range['amount_per_seat'] as String;
      allocated += BigInt.from(last-first+1) * scaled(amount);
    }
    if (allocated != scaled(total)) {
      throw const FormatException('Seat allocations must exactly equal total budget.');
    }
    return ranges;
  }

  int _decimalScale(String value) {
    final dot = value.indexOf('.');
    return dot < 0 ? 0 : value.length-dot-1;
  }

  Map<String, dynamic> _decisionFields(Map<String, dynamic> body) {
    const keys = {
      'decision','reason','approve_headcount_exception','approve_budget_exception',
    };
    _onlyKeys(body, keys);
    final decision = body['decision'];
    if (decision is! String || !{'approve','reject'}.contains(decision)) {
      throw const FormatException('Invalid decision.');
    }
    final reason = _text(body['reason'], 'reason', 2000, required: decision == 'reject' ||
          body['approve_headcount_exception'] == true ||
          body['approve_budget_exception'] == true);
    return {
      'decision': decision,
      'reason': reason,
      'approve_headcount_exception':
          _boolean(body['approve_headcount_exception'], 'approve_headcount_exception'),
      'approve_budget_exception':
          _boolean(body['approve_budget_exception'], 'approve_budget_exception'),
    };
  }

  Map<String, dynamic> _reasonFields(Map<String, dynamic> body) {
    _onlyKeys(body, const {'reason'});
    return {'reason': _text(body['reason'], 'reason', 2000, required: true)};
  }

  List<Map<String, dynamic>> _policyFields(Map<String, dynamic> body) {
    _onlyKeys(body, const {'inserted_levels'});
    final value = body['inserted_levels'];
    if (value is! List || value.length > 30) {
      throw const FormatException('Invalid inserted_levels.');
    }
    final result = <Map<String, dynamic>>[];
    final keys = <String>{};
    final positions = <int>{};
    for (final item in value) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Invalid inserted level.');
      }
      _onlyKeys(item, const {'stage_key','position','permission'});
      final stage = item['stage_key'];
      final position = item['position'];
      final permission = item['permission'];
      if (stage is! String ||
          !RegExp(r'^[a-z][a-z0-9_]{1,39}$').hasMatch(stage) ||
          {'hr','senior'}.contains(stage) ||
          !keys.add(stage) ||
          position is! int ||
          position < 2 || position > 31 ||
          !positions.add(position) ||
          permission != 'recruitment.approve.inserted.' + stage) {
        throw const FormatException('Invalid inserted level.');
      }
      result.add({
        'stage_key': stage,
        'position': position,
        'permission': permission,
      });
    }
    result.sort((a,b) => (a['position'] as int).compareTo(b['position'] as int));
    return result;
  }

  Map<String, dynamic> _listQuery(HttpRequest request) {
    const allowed = {'status','limit','offset'};
    if (request.uri.queryParameters.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unsupported query parameter.');
    }
    final query = request.uri.queryParameters;
    final status = query['status'];
    const statuses = {
      'draft','pending_approval','approved','rejected','cancelled','closed',
    };
    if (status != null && !statuses.contains(status)) {
      throw const FormatException('Invalid status.');
    }
    int number(String key, int fallback, int max) {
      final raw = query[key];
      if (raw == null) return fallback;
      final parsed = int.tryParse(raw);
      if (parsed == null || parsed < 0 || parsed > max) {
        throw FormatException('Invalid $key.');
      }
      return parsed;
    }
    final limit = number('limit', 100, 200);
    final offset = number('offset', 0, 100000);
    if (limit < 1) throw const FormatException('Invalid limit.');
    return {'status': status, 'limit': limit, 'offset': offset};
  }

  String _uuid(Object? value, String name) {
    if (value is! String ||
        !RegExp('^$directoryUuid\$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $name.');
    }
    return value.toLowerCase();
  }

  String? _optionalUuid(Object? value, String name) =>
      value == null ? null : _uuid(value,name);

  String? _amount(Object? value) {
    if (value == null) return null;
    if (value is! String ||
        value.length > 21 ||
        !RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(value)) {
      throw const FormatException('Invalid budget_amount.');
    }
    final parts = value.split('.');
    if (parts.first.length > 16 ||
        (parts.length == 2 && parts[1].length > 4)) {
      throw const FormatException('Invalid budget_amount.');
    }
    return value;
  }

  String? _currency(Object? value) {
    if (value == null) return null;
    if (value is! String || !{'USD','LBP'}.contains(value)) {
      throw const FormatException('Invalid budget_currency.');
    }
    return value;
  }

  bool _boolean(Object? value, String name) {
    if (value is! bool) throw FormatException('Invalid $name.');
    return value;
  }

  String _text(Object? value,String name,int max,{bool required=false}) {
    final raw = value ?? '';
    if (raw is! String || raw.contains('\u0000') ||
        raw.trim().runes.length > max ||
        (required && raw.trim().isEmpty)) {
      throw FormatException('Invalid $name.');
    }
    return raw.trim();
  }

  int _policyVersion(HttpRequest request) {
    final value = int.tryParse(request.headers.value('if-match') ?? '');
    if (value == null || value < 0 || value > 2147483646) {
      throw const FormatException('Invalid policy version.');
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Recruitment request is too large.');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Recruitment request object is required.');
    }
    return value;
  }

  Future<void> _emptyBody(HttpRequest request) async {
    var hasBytes = false;
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (chunk.isNotEmpty) hasBytes = true;
    });
    if (hasBytes) throw const FormatException('Body must be empty.');
  }

  void _onlyKeys(Map<String, dynamic> body, Set<String> allowed) {
    if (body.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unexpected recruitment request field.');
    }
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query unsupported.');
  }
}
).hasMatch(value)) {
      throw const FormatException('Invalid budget_amount.');
    }
    final parts = value.split('.');
    if (parts.first.length > 16 || parts.length == 2 && parts[1].length > 4) {
      throw const FormatException('Invalid budget_amount.');
    }
    return value;
  }

  String? _currency(Object? value) {
    if (value == null) return null;
    if (value is! String || !{'USD','LBP'}.contains(value)) {
      throw const FormatException('Invalid budget_currency.');
    }
    return value;
  }

  bool _boolean(Object? value, String name) {
    if (value is! bool) throw FormatException('Invalid $name.');
    return value;
  }

  String _text(Object? value,String name,int max,{bool required=false}) {
    final raw = value ?? '';
    if (raw is! String || raw.contains('\u0000') ||
        raw.trim().runes.length > max ||
        (required && raw.trim().isEmpty)) {
      throw FormatException('Invalid $name.');
    }
    return raw.trim();
  }

  int _policyVersion(HttpRequest request) {
    final value = int.tryParse(request.headers.value('if-match') ?? '');
    if (value == null || value < 0 || value > 2147483646) {
      throw const FormatException('Invalid policy version.');
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Recruitment request is too large.');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Recruitment request object is required.');
    }
    return value;
  }

  Future<void> _emptyBody(HttpRequest request) async {
    var hasBytes = false;
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (chunk.isNotEmpty) hasBytes = true;
    });
    if (hasBytes) throw const FormatException('Body must be empty.');
  }

  void _onlyKeys(Map<String, dynamic> body, Set<String> allowed) {
    if (body.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unexpected recruitment request field.');
    }
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query unsupported.');
  }
}
