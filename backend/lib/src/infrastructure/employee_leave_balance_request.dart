import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_leave_balance_engine.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeLeaveBalanceRequest {
  EmployeeLeaveBalanceRequest(this.store, this.engine);

  final Store store;
  final EmployeeLeaveBalanceEngine engine;

  static final _base = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/leave-balances$',
    caseSensitive: false,
  );
  static final _child = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/leave-balances/(accruals|adjustments|opening-imports|allocation-candidates)$',
    caseSensitive: false,
  );
  static final _review = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/leave-balances/opening-imports/($directoryUuid)/review$',
    caseSensitive: false,
  );
  static const _leaveTypes = EmployeeLeaveBalanceEngine.leaveTypes;
  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  Future<bool> handle(HttpRequest request) async {
    final base = _base.firstMatch(request.uri.path);
    final child = _child.firstMatch(request.uri.path);
    final review = _review.firstMatch(request.uri.path);
    final matched = base ?? child ?? review;
    if (matched == null) return false;
    final company = matched.group(1)!.toLowerCase();
    final employee = matched.group(2)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      final openingQueueRead = child != null &&
          child.group(3) == 'opening-imports' &&
          request.method == 'GET';
      final allocationCandidatesRead = child != null &&
          child.group(3) == 'allocation-candidates' &&
          request.method == 'GET';
      if (base != null && request.method == 'GET') {
        final query = request.uri.queryParametersAll;
        if (!_keys(query, {'leave_type', 'as_of'}) ||
            query.values.any((values) => values.length != 1)) {
          throw const FormatException('Invalid balance query');
        }
        final leaveType = _leaveType(request.uri.queryParameters['leave_type']);
        final asOf = _date(request.uri.queryParameters['as_of']);
        jsonReply(request.response, 200, await engine.balance(
          actor: actor,
          company: company,
          employee: employee,
          leaveType: leaveType,
          asOf: asOf,
        ));
        return true;
      }
      if ((base != null && request.method != 'GET') ||
          (child != null && request.method != 'POST' &&
              !openingQueueRead && !allocationCandidatesRead) ||
          (child != null && child.group(3) == 'allocation-candidates' &&
              !allocationCandidatesRead) ||
          (review != null && request.method != 'POST')) {
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      }
      if (openingQueueRead) {
        if (request.uri.queryParameters.isNotEmpty) {
          throw const FormatException('Invalid opening queue query');
        }
        jsonReply(request.response, 200, await engine.pendingOpenings(
          actor: actor,
          company: company,
          employee: employee,
        ));
        return true;
      }
      if (allocationCandidatesRead) {
        final query = request.uri.queryParametersAll;
        if (!_keys(query, {'leave_type', 'effective_on'}) ||
            query.values.any((values) => values.length != 1)) {
          throw const FormatException('Invalid allocation candidate query');
        }
        jsonReply(request.response, 200, await engine.allocationCandidates(
          actor: actor,
          company: company,
          employee: employee,
          leaveType: _leaveType(request.uri.queryParameters['leave_type']),
          effectiveOn: _date(request.uri.queryParameters['effective_on']),
        ));
        return true;
      }
      final operation = operationId(request);
      if (child != null) {
        final body = await _body(request);
        final childKind = child.group(3)!;
        if (childKind == 'accruals') {
          if (!_keys(body, {'leave_type', 'through_date'})) {
            throw const FormatException('Invalid accrual');
          }
          final result = await engine.accrue(
            actor: actor,
            company: company,
            employee: employee,
            operation: operation,
            ledgerVersion: _ledgerVersion(request),
            leaveType: _leaveType(body['leave_type']),
            throughDate: _date(body['through_date']),
          );
          jsonReply(request.response, 200, result);
          return true;
        }
        if (childKind == 'adjustments') {
          const required = {
            'leave_type',
            'amount',
            'unit',
            'effective_on',
            'source',
            'reason',
          };
          const optional = {'allocations'};
          if (!body.keys.toSet().containsAll(required) ||
              body.keys.any((key) =>
                  !required.contains(key) && !optional.contains(key))) {
            throw const FormatException('Invalid adjustment');
          }
          final amount = validateLeaveBalanceDecimal(body['amount'], signed: true);
          if (_isZero(amount)) throw const FormatException('Invalid adjustment amount');
          final unit = _unit(body['unit']);
          final source = _source(body['source']);
          final reason = _reason(body['reason']);
          jsonReply(request.response, 201, await engine.adjust(
            actor: actor,
            company: company,
            employee: employee,
            operation: operation,
            ledgerVersion: _ledgerVersion(request),
            leaveType: _leaveType(body['leave_type']),
            amount: amount,
            unit: unit,
            effectiveOn: _date(body['effective_on']),
            source: source,
            reason: reason,
            allocations: body.containsKey('allocations')
                ? _allocations(body['allocations'])
                : null,
          ));
          return true;
        }
        if (!_keys(body, {
          'leave_type',
          'amount',
          'unit',
          'effective_on',
          'source',
          'reason',
        })) {
          throw const FormatException('Invalid opening import');
        }
        final amount = validateLeaveBalanceDecimal(body['amount']);
        if (_isZero(amount)) throw const FormatException('Invalid opening amount');
        jsonReply(request.response, 201, await engine.prepareOpening(
          actor: actor,
          company: company,
          employee: employee,
          operation: operation,
          leaveType: _leaveType(body['leave_type']),
          amount: amount,
          unit: _unit(body['unit']),
          effectiveOn: _date(body['effective_on']),
          source: _source(body['source']),
          reason: _reason(body['reason']),
        ));
        return true;
      }
      final body = await _body(request);
      if (!_keys(body, {'decision'}) ||
          !{'approve', 'reject'}.contains(body['decision'])) {
        throw const FormatException('Invalid opening review');
      }
      jsonReply(request.response, 200, await engine.reviewOpening(
        actor: actor,
        company: company,
        employee: employee,
        requestId: review!.group(3)!.toLowerCase(),
        operation: operation,
        ledgerVersion: _ledgerVersion(request),
        decision: body['decision'] as String,
      ));
      return true;
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on LeaveBalanceUnresolved {
      jsonReply(request.response, 409, {'error': 'leave_balance_unresolved'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22P02' || '22007' || '22003':
          jsonReply(request.response, 400, {'error': 'invalid_leave_balance'});
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_leave_balance'});
    }
    return true;
  }

  static Future<Map<String, dynamic>> _body(HttpRequest request) async {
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
      throw const FormatException('Object required');
    }
    return decoded;
  }

  static bool _keys(Map<String, dynamic> object, Set<String> expected) =>
      object.keys.toSet().length == expected.length &&
      object.keys.every(expected.contains);

  static String _leaveType(Object? value) {
    if (value is! String || !_leaveTypes.contains(value)) {
      throw const FormatException('Invalid leave type');
    }
    return value;
  }

  static String _unit(Object? value) {
    if (value is! String || !{'days', 'hours'}.contains(value)) {
      throw const FormatException('Invalid unit');
    }
    return value;
  }

  static String _date(Object? value) {
    if (value is! String || !_datePattern.hasMatch(value)) {
      throw const FormatException('Invalid date');
    }
    final date = DateTime.tryParse('${value}T00:00:00Z');
    if (date == null ||
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}' !=
            value) {
      throw const FormatException('Invalid date');
    }
    return value;
  }

  static int _ledgerVersion(HttpRequest request) {
    final raw = request.headers.value('if-match') ?? '';
    if (!RegExp(r'^(0|[1-9][0-9]{0,9})$').hasMatch(raw)) {
      throw const FormatException('Invalid ledger version');
    }
    final value = int.parse(raw);
    if (value > 2147483647) throw const FormatException('Invalid ledger version');
    return value;
  }

  static Map<String, dynamic> _source(Object? value) {
    if (value is! Map<String, dynamic> || !_keys(value, {'kind', 'reference'})) {
      throw const FormatException('Invalid source');
    }
    final kind = value['kind'];
    final reference = value['reference'];
    if (kind is! String ||
        reference is! String ||
        kind.trim().isEmpty ||
        reference.trim().isEmpty ||
        kind.runes.length > 80 ||
        reference.runes.length > 320 ||
        kind.contains('\u0000') ||
        reference.contains('\u0000')) {
      throw const FormatException('Invalid source');
    }
    return {'kind': kind.trim(), 'reference': reference.trim()};
  }

  static String _reason(Object? value) {
    if (value is! String ||
        value.trim().isEmpty ||
        value.runes.length > 2000 ||
        value.contains('\u0000')) {
      throw const FormatException('Invalid reason');
    }
    return value.trim();
  }

  static List<Map<String, String>> _allocations(Object? value) {
    if (value is! List || value.isEmpty || value.length > 128) {
      throw const FormatException('Invalid lot allocations');
    }
    final uuid = RegExp(
      r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
      caseSensitive: false,
    );
    final seen = <String>{};
    return [
      for (final raw in value)
        if (raw is Map<String, dynamic> &&
            _keys(raw, {'lot_id', 'amount'}) &&
            raw['lot_id'] is String &&
            uuid.hasMatch(raw['lot_id'] as String) &&
            raw['amount'] is String)
          _parseAllocation(raw, seen)
        else
          throw const FormatException('Invalid lot allocation'),
    ];
  }

  static Map<String, String> _parseAllocation(
    Map<String, dynamic> raw,
    Set<String> seen,
  ) {
    final id = (raw['lot_id'] as String).toLowerCase();
    final amount = validateLeaveBalanceDecimal(raw['amount']);
    if (!seen.add(id)) throw const FormatException('Duplicate lot allocation');
    return {'lot_id': id, 'amount': amount};
  }

  static bool _isZero(String value) =>
      value.replaceAll('.', '').split('').every((digit) => digit == '0');
}
