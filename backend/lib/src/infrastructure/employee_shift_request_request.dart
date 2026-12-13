import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_shift_requests.dart';
import '../data/store.dart';
import 'directory_input.dart';
import 'employee_work_schedule_request.dart';

final class EmployeeShiftRequestRequest {
  EmployeeShiftRequestRequest(this.store, this.shifts, this.scheduleInput);

  final Store store;
  final EmployeeShiftRequests shifts;
  final EmployeeWorkScheduleRequest scheduleInput;

  static final _mine = RegExp(
    '/v1/companies/($directoryUuid)/my-shift-requests(?:/($directoryUuid)/withdraw)?$',
    caseSensitive: false,
  );
  static final _invitations = RegExp(
    '/v1/companies/($directoryUuid)/shift-swap-invitations$',
    caseSensitive: false,
  );
  static final _requests = RegExp(
    '/v1/companies/($directoryUuid)/shift-requests(?:/($directoryUuid)/(peer-response|approval-decision))?$',
    caseSensitive: false,
  );
  static final _reviewQueue = RegExp(
    '/v1/companies/($directoryUuid)/shift-requests/review-queue$',
    caseSensitive: false,
  );
  static final _policies = RegExp(
    '/v1/companies/($directoryUuid)/shift-approval-policies(?:/($directoryUuid))?(?:/eligible-reviewers)?$',
    caseSensitive: false,
  );
  static final _eligible = RegExp(
    '/v1/companies/($directoryUuid)/shift-approval-policies/eligible-reviewers$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final mine = _mine.matchAsPrefix(request.uri.path);
    final invitations = _invitations.matchAsPrefix(request.uri.path);
    final requests = _requests.matchAsPrefix(request.uri.path);
    final reviewQueue = _reviewQueue.matchAsPrefix(request.uri.path);
    final eligible = _eligible.matchAsPrefix(request.uri.path);
    final policies = _policies.matchAsPrefix(request.uri.path);
    final match = mine ?? invitations ?? requests ?? reviewQueue ?? eligible ?? policies;
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (mine != null) {
        final id = mine.group(2)?.toLowerCase();
        if (id == null && request.method == 'GET') {
          _noQuery(request);
          jsonReply(request.response, 200,
            await shifts.mine(actor: actor, company: company));
          return true;
        }
        if (id != null && request.method == 'POST') {
          _noQuery(request);
          final body = await _body(request);
          if (body.isNotEmpty) throw const FormatException('Body must be empty');
          jsonReply(request.response, 200, await shifts.withdraw(
            actor: actor, company: company, request: id,
            operation: operationId(request), version: expectedVersion(request),
          ));
          return true;
        }
      }
      if (invitations != null && request.method == 'GET') {
        _noQuery(request);
        jsonReply(request.response, 200,
          await shifts.invitations(actor: actor, company: company));
        return true;
      }
      if (reviewQueue != null && request.method == 'GET') {
        _noQuery(request);
        jsonReply(request.response, 200,
          await shifts.reviewQueue(actor: actor, company: company));
        return true;
      }
      if (requests != null) {
        final id = requests.group(2)?.toLowerCase();
        final action = requests.group(3)?.toLowerCase();
        if (id == null && action == null && request.method == 'POST') {
          _noQuery(request);
          final body = await _body(request);
          final kind = body['kind'];
          final effectiveOn = _date(body['effective_on']);
          if (kind == 'self_change') {
            _keys(body, {'kind','effective_on','change'});
            final change = body['change'];
            if (change is! Map<String, dynamic>) {
              throw const FormatException('Invalid shift request change');
            }
            final normalized = scheduleInput.parseShiftRequestChange(
              effectiveOn, change,
            );
            jsonReply(request.response, 201, await shifts.create(
              actor: actor, company: company,
              operation: operationId(request), kind: kind,
              effectiveOn: effectiveOn, change: normalized, peerEmployee: null,
            ));
            return true;
          }
          if (kind == 'swap') {
            _keys(body, {'kind','effective_on','peer_employee_id'});
            final peer = _uuid(body['peer_employee_id']);
            jsonReply(request.response, 201, await shifts.create(
              actor: actor, company: company,
              operation: operationId(request), kind: kind,
              effectiveOn: effectiveOn, change: null, peerEmployee: peer,
            ));
            return true;
          }
          throw const FormatException('Invalid shift request kind');
        }
        if (id != null && action == 'peer-response' && request.method == 'POST') {
          _noQuery(request);
          final body = await _body(request);
          final decision = body['decision'];
          if (decision == 'accepted') {
            _keys(body, {'decision'});
          } else if (decision == 'rejected') {
            _keys(body, {'decision','reason'});
          } else {
            throw const FormatException('Invalid peer decision');
          }
          final reason = decision == 'rejected'
              ? _text(body['reason'], required: true)
              : null;
          jsonReply(request.response, 200, await shifts.respondToSwap(
            actor: actor, company: company, request: id,
            operation: operationId(request), version: expectedVersion(request),
            decision: decision as String, reason: reason,
          ));
          return true;
        }
        if (id != null && action == 'approval-decision' && request.method == 'POST') {
          _noQuery(request);
          final body = await _body(request);
          final decision = body['decision'];
          if (decision == 'approved') {
            _keys(body, {'decision'});
          } else if (decision == 'rejected') {
            _keys(body, {'decision','reason'});
          } else {
            throw const FormatException('Invalid approval decision');
          }
          final reason = decision == 'rejected'
              ? _text(body['reason'], required: true)
              : null;
          jsonReply(request.response, 200, await shifts.decide(
            actor: actor, company: company, request: id,
            operation: operationId(request), version: expectedVersion(request),
            decision: decision as String, reason: reason,
          ));
          return true;
        }
      }
      if (eligible != null && request.method == 'GET') {
        final branchValue = request.uri.queryParameters['branch_id'];
        if (request.uri.queryParameters.length != 1 || branchValue == null) {
          throw const FormatException('branch_id query is required');
        }
        final branch = branchValue == 'company' ? null : _uuid(branchValue);
        jsonReply(request.response, 200, await shifts.eligibleReviewers(
          actor: actor, company: company, branch: branchValue == 'company'
              ? 'company' : branch,
        ));
        return true;
      }
      if (policies != null) {
        final id = policies.group(2)?.toLowerCase();
        if (id == null && request.method == 'GET') {
          _noQuery(request);
          jsonReply(request.response, 200,
            await shifts.policies(actor: actor, company: company));
          return true;
        }
        if (id == null && request.method == 'POST') {
          _noQuery(request);
          final body = await _body(request);
          _keys(body, {'branch_id','stages'});
          final stages = _reviewers(body['stages']);
          jsonReply(request.response, 201, await shifts.savePolicy(
            actor: actor, company: company, operation: operationId(request),
            id: null, branch: _optionalUuid(body['branch_id']), version: null,
            active: true, reviewers: stages,
          ));
          return true;
        }
        if (id != null && request.method == 'PUT') {
          _noQuery(request);
          final body = await _body(request);
          _keys(body, {'active','stages'});
          if (body['active'] is! bool) {
            throw const FormatException('Invalid policy active flag');
          }
          jsonReply(request.response, 200, await shifts.savePolicy(
            actor: actor, company: company, operation: operationId(request),
            id: id, branch: await shifts.policyBranch(
              actor: actor, company: company, id: id,
            ), version: expectedVersion(request),
            active: body['active'] as bool, reviewers: _reviewers(body['stages']),
          ));
          return true;
        }
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on ShiftRequestNotFound {
      jsonReply(request.response, 404, {'error': 'shift_request_not_found'});
    } on ShiftPolicyNotFound {
      jsonReply(request.response, 404, {'error': 'shift_policy_not_found'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'shift_request_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_shift_request'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505' || '55P03':
          jsonReply(request.response, 409, {'error': 'shift_request_conflict'});
        case '23503' || '23514' || '22P02' || '22023':
          jsonReply(request.response, 400, {'error': 'invalid_shift_request'});
        default:
          rethrow;
      }
    }
    return true;
  }

  List<String> _reviewers(Object? value) {
    if (value is! List<dynamic> || value.isEmpty || value.length > 32 ||
        value.any((item) => item is! Map<String, dynamic>)) {
      throw const FormatException('Invalid shift approval stages');
    }
    return [
      for (final item in value)
        _stageReviewer(item as Map<String, dynamic>),
    ];
  }

  String _stageReviewer(Map<String, dynamic> stage) {
    _keys(stage, {'reviewer_user_id'});
    return _uuid(stage['reviewer_user_id']);
  }

  void _keys(Map<String, dynamic> body, Set<String> allowed) {
    if (body.keys.toSet().length != allowed.length ||
        !body.keys.toSet().containsAll(allowed)) {
      throw const FormatException('Invalid shift request fields');
    }
  }

  String _uuid(Object? value) {
    if (value is! String || !RegExp('^$directoryUuid$', caseSensitive: false)
        .hasMatch(value)) {
      throw const FormatException('Invalid UUID');
    }
    return value.toLowerCase();
  }

  String? _optionalUuid(Object? value) => value == null ? null : _uuid(value);

  String _date(Object? value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const FormatException('Invalid date');
    }
    final date = DateTime.tryParse(value);
    if (date == null || date.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Invalid date');
    }
    return value;
  }

  String _text(Object? value, {bool required = false}) {
    if (value is! String || value.contains('\u0000') || value.runes.length > 500 ||
        (required && value.trim().isEmpty)) {
      throw const FormatException('Invalid reason');
    }
    return value.trim();
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Unexpected query');
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid shift request');
    }
    return value;
  }
}
