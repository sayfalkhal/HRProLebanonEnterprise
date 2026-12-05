import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/store.dart';
import '../data/travel_requests.dart';
import 'directory_input.dart';

final class TravelRequestsRequest {
  TravelRequestsRequest(this.store, this.travel);

  final Store store;
  final TravelRequests travel;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/travel/'
    '(requests|read-subjects|read-requests|approval-policies|reviewers|branches|review-queue)'
    '(?:/($directoryUuid)(?:/(submit|cancel|decision|amendments))?)?',
    caseSensitive: false,
  );
  static const _requestFields = {
    'employee_id','destination','business_purpose','departure_on','return_on',
    'branch_id','project_id','cost_center_id','estimated_amount',
    'estimated_currency','status',
  };
  static const _amendmentFields = {
    'kind','destination','business_purpose','departure_on','return_on',
    'branch_id','project_id','cost_center_id','estimated_amount',
    'estimated_currency',
  };
  static const _policyFields = {'branch_id','reviewer_user_ids'};

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final resource = match.group(2)!.toLowerCase();
    final id = match.group(3)?.toLowerCase();
    final action = match.group(4)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && resource == 'branches' && id == null) {
        _noQuery(request);
        jsonReply(request.response, 200,
          await travel.branches(actor: actor, company: company));
        return true;
      }
      if (request.method == 'GET' && resource == 'reviewers' && id == null) {
        final branch = _queryBranch(request);
        jsonReply(request.response, 200, await travel.reviewers(
          actor: actor, company: company, branch: branch,
        ));
        return true;
      }
      if (request.method == 'GET' && resource == 'review-queue' && id == null) {
        final branch = _queryBranch(request);
        jsonReply(request.response, 200, await travel.reviewQueue(
          actor: actor, company: company, branch: branch,
        ));
        return true;
      }
      if (request.method == 'GET' && resource == 'read-subjects' && id == null) {
        _noQuery(request);
        jsonReply(request.response, 200, await travel.readSubjects(
          actor: actor, company: company,
        ));
        return true;
      }
      if (request.method == 'GET' && resource == 'read-requests' && id == null) {
        final employee = _queryEmployee(request);
        jsonReply(request.response, 200, await travel.listEmployeeRead(
          actor: actor, company: company, employee: employee,
        ));
        return true;
      }
      if (request.method == 'GET' && resource == 'approval-policies' && id == null) {
        final branch = _queryBranch(request);
        jsonReply(request.response, 200, await travel.policies(
          actor: actor, company: company, branch: branch,
        ));
        return true;
      }
      if (request.method == 'POST' && resource == 'approval-policies' && id == null) {
        _noQuery(request);
        final body = await _body(request);
        _keys(body, _policyFields);
        final branch = _optionalUuid(body, 'branch_id');
        final policy = await travel.createPolicy(
          actor: actor,
          company: company,
          operation: operationId(request),
          branch: branch,
          reviewers: _reviewers(body),
        );
        jsonReply(request.response, 201, policy);
        return true;
      }
      if (request.method == 'PATCH' && resource == 'approval-policies' && id != null) {
        _noQuery(request);
        final body = await _body(request);
        _keys(body, _policyFields);
        final policy = await travel.updatePolicy(
          actor: actor,
          company: company,
          id: id,
          operation: operationId(request),
          version: expectedVersion(request),
          branch: _optionalUuid(body, 'branch_id'),
          reviewers: _reviewers(body),
        );
        jsonReply(request.response, 200, policy);
        return true;
      }
      if (request.method == 'GET' && resource == 'requests' && id == null) {
        final employee = _queryEmployee(request);
        jsonReply(request.response, 200, await travel.listEmployee(
          actor: actor, company: company, employee: employee,
        ));
        return true;
      }
      if (request.method == 'GET' && resource == 'requests' && id != null && action == null) {
        _noQuery(request);
        jsonReply(request.response, 200,
          await travel.getRequest(actor: actor, company: company, id: id));
        return true;
      }
      if (request.method == 'POST' && resource == 'requests' && id == null) {
        _noQuery(request);
        final body = await _body(request);
        _keys(body, _requestFields);
        final fields = _requestInput(body);
        if (fields['status'] != 'draft') {
          throw const FormatException('Create as draft only');
        }
        final result = await travel.createRequest(
          actor: actor,
          company: company,
          operation: operationId(request),
          employee: _uuid(body, 'employee_id'),
          fields: fields,
        );
        jsonReply(request.response, 201, result);
        return true;
      }
      if (request.method == 'PATCH' && resource == 'requests' && id != null && action == null) {
        _noQuery(request);
        final body = await _body(request);
        _keys(body, _requestFields);
        final fields = _requestInput(body);
        if (fields['status'] != 'draft') {
          throw const FormatException('Draft update only');
        }
        final result = await travel.updateDraft(
          actor: actor,
          company: company,
          id: id,
          operation: operationId(request),
          version: expectedVersion(request),
          employee: _uuid(body, 'employee_id'),
          fields: fields,
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      if (request.method == 'POST' && resource == 'requests' && id != null &&
          {'submit','cancel'}.contains(action)) {
        _noQuery(request);
        final body = await _body(request);
        _keys(body, const {});
        final result = action == 'submit'
            ? await travel.submit(
                actor: actor,
                company: company,
                id: id,
                operation: operationId(request),
                version: expectedVersion(request),
              )
            : await travel.cancel(
                actor: actor,
                company: company,
                id: id,
                operation: operationId(request),
                version: expectedVersion(request),
              );
        jsonReply(request.response, 200, result);
        return true;
      }
      if (request.method == 'POST' && resource == 'requests' && id != null && action == 'decision') {
        _noQuery(request);
        final body = await _body(request);
        _keys(body, const {'decision','reason'});
        final decision = _text(body, 'decision', 16);
        if (!{'approved','rejected'}.contains(decision)) {
          throw const FormatException('Invalid decision');
        }
        final reason = _optionalText(body, 'reason', 2000);
        if (decision == 'rejected' && (reason == null || reason.isEmpty) ||
            decision == 'approved' && reason != null) {
          throw const FormatException('Invalid decision reason');
        }
        final result = await travel.decide(
          actor: actor,
          company: company,
          id: id,
          operation: operationId(request),
          version: expectedVersion(request),
          decision: decision,
          reason: reason,
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      if (request.method == 'POST' && resource == 'requests' && id != null && action == 'amendments') {
        _noQuery(request);
        final body = await _body(request);
        final kind = _text(body, 'kind', 24);
        if (kind == 'cancellation') {
          _keys(body, const {'kind'});
          final result = await travel.amend(
            actor: actor,
            company: company,
            id: id,
            operation: operationId(request),
            version: expectedVersion(request),
            fields: const {},
            kind: kind,
          );
          jsonReply(request.response, 202, result);
          return true;
        }
        if (kind != 'amendment') throw const FormatException('Invalid amendment kind');
        _keys(body, _amendmentFields);
        final fields = _amendmentInput(body);
        final result = await travel.amend(
          actor: actor,
          company: company,
          id: id,
          operation: operationId(request),
          version: expectedVersion(request),
          fields: fields,
          kind: kind,
        );
        jsonReply(request.response, 202, result);
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'travel_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_travel_request'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505' || '55P03':
          jsonReply(request.response, 409, {'error': 'travel_conflict'});
        case '23503' || '23514' || '22P02' || '22023':
          jsonReply(request.response, 400, {'error': 'invalid_travel_request'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _requestInput(Map<String, dynamic> body) {
    final status = _text(body, 'status', 16);
    if (!{'draft','submitted'}.contains(status)) {
      throw const FormatException('Invalid travel request status');
    }
    final amount = _amount(body, 'estimated_amount');
    final currency = _currency(body, 'estimated_currency');
    if ((amount == null) != (currency == null)) {
      throw const FormatException('Estimate amount and currency must be paired');
    }
    final departure = _date(body, 'departure_on');
    final returning = _date(body, 'return_on');
    if (returning.compareTo(departure) < 0) {
      throw const FormatException('Return date precedes departure');
    }
    return {
      'branch_id': _optionalUuid(body, 'branch_id'),
      'destination': _text(body, 'destination', 240),
      'business_purpose': _text(body, 'business_purpose', 4000),
      'departure_on': departure,
      'return_on': returning,
      'project_id': _optionalUuid(body, 'project_id'),
      'cost_center_id': _optionalUuid(body, 'cost_center_id'),
      'estimated_amount': amount,
      'estimated_currency': currency,
      'status': status,
    };
  }

  Map<String, dynamic> _amendmentInput(Map<String, dynamic> body) {
    final request = _requestInput({...body, 'employee_id': '00000000-0000-0000-0000-000000000000', 'status': 'draft'});
    request.remove('status');
    return request;
  }

  List<String> _reviewers(Map<String, dynamic> body) {
    final value = body['reviewer_user_ids'];
    if (value is! List<dynamic> || value.length < 2 || value.length > 16 ||
        value.any((v) => v is! String ||
          !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(v))) {
      throw const FormatException('Invalid reviewer list');
    }
    final ids = value.map((v) => (v as String).toLowerCase()).toList();
    if (ids.toSet().length != ids.length) {
      throw const FormatException('Reviewer IDs must be distinct');
    }
    return ids;
  }

  void _keys(Map<String, dynamic> body, Set<String> allowed) {
    if (body.keys.toSet().difference(allowed).isNotEmpty ||
        !body.keys.toSet().containsAll(allowed)) {
      throw const FormatException('Unexpected travel fields');
    }
  }

  String? _queryBranch(HttpRequest request) {
    final query = request.uri.queryParametersAll;
    if (query.keys.any((key) => key != 'branch_id') ||
        (query['branch_id']?.length ?? 0) > 1) {
      throw const FormatException('Invalid travel query');
    }
    return _queryUuid(query['branch_id']?.single, 'branch_id');
  }

  String _queryEmployee(HttpRequest request) {
    final query = request.uri.queryParametersAll;
    if (query.keys.length != 1 || !query.containsKey('employee_id') ||
        query['employee_id']?.length != 1) {
      throw const FormatException('Exactly one employee_id is required');
    }
    return _queryUuid(query['employee_id']!.single, 'employee_id')!;
  }

  String? _queryUuid(String? value, String field) {
    if (value == null) return null;
    if (!RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $field');
    }
    return value.toLowerCase();
  }

  String _uuid(Map<String, dynamic> body, String key) {
    final value = body[key];
    if (value is! String ||
        !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value.toLowerCase();
  }

  String? _optionalUuid(Map<String, dynamic> body, String key) {
    if (!body.containsKey(key)) throw FormatException('Missing $key');
    final value = body[key];
    if (value == null) return null;
    if (value is! String ||
        !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value.toLowerCase();
  }

  String _date(Map<String, dynamic> body, String key) {
    final value = _text(body, key, 10);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toUtc().toIso8601String().substring(0, 10) != value) {
      throw FormatException('Invalid $key');
    }
    return value;
  }

  String? _amount(Map<String, dynamic> body, String key) {
    if (!body.containsKey(key)) throw FormatException('Missing $key');
    final value = body[key];
    if (value == null) return null;
    if (value is! String ||
        !RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value;
  }

  String? _currency(Map<String, dynamic> body, String key) {
    if (!body.containsKey(key)) throw FormatException('Missing $key');
    final value = body[key];
    if (value == null) return null;
    if (value is! String || !RegExp(r'^[A-Z]{3}$').hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value;
  }

  String _text(Map<String, dynamic> body, String key, int max) {
    final value = body[key];
    if (value is! String || value.contains('\u0000') ||
        value.trim().isEmpty || value.trim().runes.length > max) {
      throw FormatException('Invalid $key');
    }
    return value.trim();
  }

  String? _optionalText(Map<String, dynamic> body, String key, int max) {
    if (!body.containsKey(key)) throw FormatException('Missing $key');
    final value = body[key];
    if (value == null) return null;
    if (value is! String || value.contains('\u0000') ||
        value.trim().isEmpty || value.trim().runes.length > max) {
      throw FormatException('Invalid $key');
    }
    return value.trim();
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 32768) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid travel request');
    }
    return value;
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.queryParametersAll.isNotEmpty) {
      throw const FormatException('Unexpected query parameters');
    }
  }
}
