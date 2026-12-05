import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/expense_claims.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class ExpenseClaimRequest {
  ExpenseClaimRequest(this.store, this.claims);

  final Store store;
  final ExpenseClaims claims;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)'
    '/expense-claims(?:/($directoryUuid)(?:/(revisions|withdraw))?)?$',
    caseSensitive: false,
  );
  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final _uuidPattern = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
    caseSensitive: false,
  );
  static final _amountPattern = RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$');
  static final _currencyPattern = RegExp(r'^[A-Z]{3}$');

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final claim = match.group(3)?.toLowerCase();
    final action = match.group(4);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.uri.queryParameters.isNotEmpty) {
        throw const FormatException('Unexpected expense claim query');
      }
      if (claim == null) {
        if (request.method == 'GET') {
          jsonReply(request.response, 200, await claims.list(
            actor: actor,
            company: company,
            employee: employee,
          ));
          return true;
        }
        if (request.method != 'POST') return _methodNotAllowed(request);
        final input = await _revisionInput(request);
        final result = await claims.createDraft(
          actor: actor,
          company: company,
          employee: employee,
          employeeVersion: expectedVersion(request),
          operation: operationId(request),
          incurredOn: input.incurredOn,
          amount: input.amount,
          currency: input.currency,
          categoryId: input.categoryId,
          projectReference: input.projectReference,
          costCenterId: input.costCenterId,
          purpose: input.purpose,
        );
        jsonReply(request.response, 201, {'claim': result});
        return true;
      }
      if (action == null) {
        if (request.method != 'GET') return _methodNotAllowed(request);
        jsonReply(request.response, 200, await claims.detail(
          actor: actor,
          company: company,
          employee: employee,
          claim: claim,
        ));
        return true;
      }
      if (request.method != 'POST') return _methodNotAllowed(request);
      if (action == 'revisions') {
        final input = await _revisionInput(request);
        final result = await claims.reviseDraft(
          actor: actor,
          company: company,
          employee: employee,
          claim: claim,
          expectedClaimVersion: expectedVersion(request),
          operation: operationId(request),
          incurredOn: input.incurredOn,
          amount: input.amount,
          currency: input.currency,
          categoryId: input.categoryId,
          projectReference: input.projectReference,
          costCenterId: input.costCenterId,
          purpose: input.purpose,
        );
        jsonReply(request.response, 200, {'claim': result});
        return true;
      }
      if (action == 'withdraw') {
        if (request.contentLength != 0) {
          throw const FormatException('Withdrawal body is not accepted');
        }
        final result = await claims.withdrawDraft(
          actor: actor,
          company: company,
          employee: employee,
          claim: claim,
          expectedClaimVersion: expectedVersion(request),
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'claim': result});
        return true;
      }
      jsonReply(request.response, 404, {'error': 'not_found'});
      return true;
    } on ExpenseClaimNotFound {
      jsonReply(request.response, 404, {'error': 'not_found'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'expense_claim_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'expense_claim_conflict'});
        case '23514' || '22P02' || '22007' || '22003':
          jsonReply(request.response, 400, {'error': 'invalid_expense_claim'});
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_expense_claim'});
    }
    return true;
  }

  Future<({
    String incurredOn,
    String amount,
    String currency,
    String? categoryId,
    String? projectReference,
    String? costCenterId,
    String purpose,
  })> _revisionInput(HttpRequest request) async {
    final body = await _body(request);
    const required = {'incurred_on', 'amount', 'currency', 'category_id', 'purpose'};
    const optional = {'project_reference', 'cost_center_id'};
    if (!body.keys.toSet().containsAll(required) ||
        body.keys.any((key) => !required.contains(key) && !optional.contains(key))) {
      throw const FormatException('Invalid expense draft fields');
    }
    return (
      incurredOn: _date(body['incurred_on']),
      amount: _amount(body['amount']),
      currency: _currency(body['currency']),
      categoryId: _nullableUuid(body['category_id']),
      projectReference: _projectReference(body['project_reference']),
      costCenterId: _nullableUuid(body['cost_center_id']),
      purpose: _purpose(body['purpose']),
    );
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Body too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('JSON object required');
    }
    return decoded;
  }

  String _date(Object? value) {
    if (value is! String || !_datePattern.hasMatch(value)) {
      throw const FormatException('Invalid incurred date');
    }
    final date = DateTime.tryParse('${value}T00:00:00Z');
    if (date == null || _dateKey(date) != value) {
      throw const FormatException('Invalid incurred date');
    }
    return value;
  }

  String _amount(Object? value) {
    if (value is! String || value.length > 100 || !_amountPattern.hasMatch(value) ||
        value.replaceAll('.', '').split('').every((digit) => digit == '0')) {
      throw const FormatException('Invalid amount');
    }
    return value;
  }

  String _currency(Object? value) {
    if (value is! String) throw const FormatException('Invalid currency');
    final normalized = value.toUpperCase();
    if (!_currencyPattern.hasMatch(normalized)) {
      throw const FormatException('Invalid currency');
    }
    return normalized;
  }

  String? _nullableUuid(Object? value) {
    if (value == null) return null;
    if (value is! String || !_uuidPattern.hasMatch(value)) {
      throw const FormatException('Invalid reference ID');
    }
    return value.toLowerCase();
  }

  String? _projectReference(Object? value) {
    if (value == null) return null;
    if (value is! String || value.trim().isEmpty ||
        value.runes.length > 200 || value.contains('\u0000')) {
      throw const FormatException('Invalid project reference');
    }
    return value.trim();
  }

  String _purpose(Object? value) {
    if (value is! String || value.trim().isEmpty ||
        value.runes.length > 2000 || value.contains('\u0000')) {
      throw const FormatException('Invalid purpose');
    }
    return value.trim();
  }

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  bool _methodNotAllowed(HttpRequest request) {
    request.response.headers.set('allow', 'GET, POST');
    jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    return true;
  }
}
