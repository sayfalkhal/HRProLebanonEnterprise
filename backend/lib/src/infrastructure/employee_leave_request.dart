import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/leave_balance_configuration.dart';
import '../data/employee_leave_balance_engine.dart';
import '../data/employee_leaves.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeLeaveRequest {
  EmployeeLeaveRequest(this.store, this.leaves);

  final Store store;
  final EmployeeLeaves leaves;
  static final _companyCalendarRoute = RegExp(
    '/v1/companies/($directoryUuid)/leaves/calendar\$',
    caseSensitive: false,
  );
  static final _leavePayPolicyRoute = RegExp(
    '/v1/companies/($directoryUuid)/leaves/pay-policies\$',
    caseSensitive: false,
  );
  static final _leaveBalancePolicyRoute = RegExp(
    '/v1/companies/($directoryUuid)/leaves/balance-policies\$',
    caseSensitive: false,
  );
  static final _compensatoryPolicyRoute = RegExp(
    '/v1/companies/($directoryUuid)/leaves/compensatory-policy\$',
    caseSensitive: false,
  );
  static final _companyRoute = RegExp(
    '/v1/companies/($directoryUuid)/leaves\$',
    caseSensitive: false,
  );
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/leaves(?:/($directoryUuid)(?:/(status|cancel))?)?\$',
    caseSensitive: false,
  );
  static final _compensatoryBalanceRoute = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/compensatory-leave-balance\$',
    caseSensitive: false,
  );
  static const _types = {
    'annual',
    'sick',
    'unpaid',
    'personal',
    'other',
    'compensatory',
  };
  static const _statuses = {'all', 'pending', 'approved', 'rejected', 'cancelled'};

  Future<bool> handle(HttpRequest request) async {
    final calendarMatch = _companyCalendarRoute.matchAsPrefix(request.uri.path);
    final payPolicyMatch = _leavePayPolicyRoute.matchAsPrefix(request.uri.path);
    final balancePolicyMatch = _leaveBalancePolicyRoute.matchAsPrefix(
      request.uri.path,
    );
    final compensatoryPolicyMatch = _compensatoryPolicyRoute.matchAsPrefix(
      request.uri.path,
    );
    final companyMatch = _companyRoute.matchAsPrefix(request.uri.path);
    final compensatoryBalanceMatch = _compensatoryBalanceRoute.matchAsPrefix(
      request.uri.path,
    );
    final match = _route.matchAsPrefix(request.uri.path);
    if ((calendarMatch == null ||
            calendarMatch.end != request.uri.path.length) &&
        (payPolicyMatch == null ||
            payPolicyMatch.end != request.uri.path.length) &&
        (balancePolicyMatch == null ||
            balancePolicyMatch.end != request.uri.path.length) &&
        (compensatoryPolicyMatch == null ||
            compensatoryPolicyMatch.end != request.uri.path.length) &&
        (companyMatch == null || companyMatch.end != request.uri.path.length) &&
        (compensatoryBalanceMatch == null ||
            compensatoryBalanceMatch.end != request.uri.path.length) &&
        (match == null || match.end != request.uri.path.length)) {
      return false;
    }
    final companyCalendar = calendarMatch != null;
    final companyQueue = companyMatch != null;
    final company =
        (calendarMatch?.group(1) ??
                payPolicyMatch?.group(1) ??
                balancePolicyMatch?.group(1) ??
                compensatoryPolicyMatch?.group(1) ??
                companyMatch?.group(1) ??
                compensatoryBalanceMatch?.group(1) ??
                match!.group(1)!)
            .toLowerCase();
    if (compensatoryBalanceMatch != null) {
      if (request.method != 'GET' || request.uri.hasQuery) {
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
        jsonReply(request.response, 200, {
          'balance': await leaves.compensatoryLeaveBalance(
            actor: actor,
            company: company,
            employee: compensatoryBalanceMatch.group(2)!.toLowerCase(),
          ),
        });
      } on OperationDenied {
        jsonReply(request.response, 403, {'error': 'forbidden'});
      }
      return true;
    }
    if (compensatoryPolicyMatch != null) {
      final token = bearerToken(request);
      final actor = token == null ? null : await store.sessionUser(token);
      if (actor == null) {
        jsonReply(request.response, 401, {'error': 'unauthorized'});
        return true;
      }
      try {
        if (request.method == 'GET') {
          final query = request.uri.queryParametersAll;
          if (query.keys.any((key) => key != 'on') ||
              query['on']?.length != 1 || query['on']?.single == null) {
            throw const FormatException('Invalid compensatory policy query');
          }
          jsonReply(request.response, 200, {
            'result': await leaves.compensatoryLeavePolicy(
              actor: actor,
              company: company,
              onDate: _date(query['on']!.single, 'policy date'),
            ),
          });
          return true;
        }
        if (request.method == 'POST') {
          final body = await _body(request);
          if (body.keys.any(
            (key) => !{'effective_from', 'expiry_mode', 'expiry_days'}
                .contains(key),
          )) {
            throw const FormatException('Invalid compensatory policy');
          }
          final effectiveFrom = _date(body['effective_from'], 'effective_from');
          final expiryMode = body['expiry_mode'];
          final expiryDays = body['expiry_days'];
          if (expiryMode is! String ||
              (body.containsKey('expiry_days') && expiryDays is! int)) {
            throw const FormatException('Invalid compensatory policy');
          }
          jsonReply(request.response, 201, {
            'policy': await leaves.setCompensatoryLeavePolicy(
              actor: actor,
              company: company,
              operation: operationId(request),
              effectiveFrom: effectiveFrom,
              expiryMode: expiryMode,
              expiryDays: expiryDays as int?,
            ),
          });
          return true;
        }
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
      } on OperationDenied {
        jsonReply(request.response, 403, {'error': 'forbidden'});
      } on OperationConflict {
        jsonReply(request.response, 409, {'error': 'employee_conflict'});
      } on FormatException {
        jsonReply(request.response, 400, {'error': 'invalid_compensatory_policy'});
      } on ServerException catch (error) {
        if (error.code == '23505' || error.code == 'P0409') {
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        } else if (error.code == '23514' || error.code == '22023' ||
            error.code == '22P02' || error.code == '22007') {
          jsonReply(request.response, 400, {'error': 'invalid_compensatory_policy'});
        } else {
          rethrow;
        }
      }
      return true;
    }
    if (balancePolicyMatch != null) {
      final token = bearerToken(request);
      final actor = token == null ? null : await store.sessionUser(token);
      if (actor == null) {
        jsonReply(request.response, 401, {'error': 'unauthorized'});
        return true;
      }
      try {
        if (request.method == 'GET') {
          final query = request.uri.queryParametersAll;
          if (query.keys.any((key) => key != 'leave_type') ||
              query.values.any((values) => values.length != 1)) {
            throw const FormatException('Invalid leave balance policy query');
          }
          final leaveType = request.uri.queryParameters['leave_type'];
          if (leaveType != null && !_types.contains(leaveType)) {
            throw const FormatException('Invalid leave type');
          }
          jsonReply(request.response, 200, {
            'policies': await leaves.leaveBalancePolicies(
              actor: actor,
              company: company,
              leaveType: leaveType,
            ),
          });
          return true;
        }
        if (request.method == 'POST') {
          if (request.uri.queryParameters.isNotEmpty) {
            throw const FormatException('Invalid leave balance policy query');
          }
          final body = await _body(request);
          final leaveType = body['leave_type'];
          final configuration = body['configuration'];
          if (body.keys.toSet().length != 3 ||
              !body.keys.toSet().containsAll(
                {'leave_type', 'effective_from', 'configuration'},
              ) ||
              leaveType is! String ||
              !_types.contains(leaveType) ||
              configuration is! Map<String, dynamic>) {
            throw const FormatException('Invalid leave balance policy');
          }
          final effectiveFrom = _date(body['effective_from'], 'effective_from');
          if (LeaveBalanceRule.consumesBalance(configuration) == null) {
            throw const FormatException(
              'New leave balance policies require an explicit balance decision',
            );
          }
          final parsedRules = LeaveBalanceRule.parse(configuration);
          LeaveBalanceRule.validateEffectiveBoundary(effectiveFrom, parsedRules);
          final policy = await leaves.createLeaveBalancePolicy(
            actor: actor,
            company: company,
            operation: operationId(request),
            leaveType: leaveType,
            effectiveFrom: effectiveFrom,
            configuration: configuration,
          );
          jsonReply(request.response, 201, {'policy': policy});
          return true;
        }
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      } on OperationDenied {
        jsonReply(request.response, 403, {'error': 'forbidden'});
      } on OperationConflict {
        jsonReply(request.response, 409, {'error': 'employee_conflict'});
      } on ServerException catch (error) {
        switch (error.code) {
          case '42501':
            jsonReply(request.response, 403, {'error': 'forbidden'});
          case '23505' || 'P0409':
            jsonReply(request.response, 409, {'error': 'employee_conflict'});
          case '23514' || '22P02' || '22007':
            jsonReply(request.response, 400, {
              'error': 'invalid_leave_balance_policy',
            });
          default:
            rethrow;
        }
      } on FormatException {
        jsonReply(request.response, 400, {
          'error': 'invalid_leave_balance_policy',
        });
      }
      return true;
    }
    if (payPolicyMatch != null) {
      final token = bearerToken(request);
      final actor = token == null ? null : await store.sessionUser(token);
      if (actor == null) {
        jsonReply(request.response, 401, {'error': 'unauthorized'});
        return true;
      }
      try {
        if (request.method == 'GET') {
          final rawDate = request.uri.queryParameters['on'];
          if (rawDate == null) {
            jsonReply(request.response, 400, {
              'error': 'invalid_pay_policy_date',
            });
            return true;
          }
          final onDate = _date(rawDate, 'policy date');
          jsonReply(request.response, 200, {
            'policies': await leaves.leavePayPolicies(
              actor: actor,
              company: company,
              onDate: onDate,
            ),
          });
          return true;
        }
        if (request.method == 'POST') {
          final body = await _body(request);
          final leaveType = body['leave_type'];
          final paidBasisPoints = body['paid_basis_points'];
          final unitBasis = body['unit_basis'];
          final periodUnits = body['units_per_payroll_period'];
          if (leaveType is! String ||
              !_types.contains(leaveType) ||
              paidBasisPoints is! int ||
              paidBasisPoints < 0 ||
              paidBasisPoints > 10000 ||
              unitBasis is! String ||
              !{'calendar_day', 'scheduled_work_day'}.contains(unitBasis) ||
              periodUnits is! int ||
              periodUnits < 1 ||
              periodUnits > 1000) {
            throw const FormatException('Invalid leave pay policy');
          }
          final effectiveFrom = _date(body['effective_from'], 'effective_from');
          final policy = await leaves.setLeavePayPolicy(
            actor: actor,
            company: company,
            operation: operationId(request),
            leaveType: leaveType,
            paidBasisPoints: paidBasisPoints,
            unitBasis: unitBasis,
            unitsPerPayrollPeriod: periodUnits,
            effectiveFrom: effectiveFrom,
          );
          jsonReply(request.response, 201, {'policy': policy});
          return true;
        }
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      } on OperationDenied {
        jsonReply(request.response, 403, {'error': 'forbidden'});
      } on OperationConflict {
        jsonReply(request.response, 409, {'error': 'employee_conflict'});
      } on ServerException catch (error) {
        switch (error.code) {
          case '23505' || 'P0409':
            jsonReply(request.response, 409, {'error': 'employee_conflict'});
          case '23514' || '22023' || '22P02' || '22007':
            jsonReply(request.response, 400, {
              'error': 'invalid_leave_pay_policy',
            });
          default:
            rethrow;
        }
      } on FormatException {
        jsonReply(request.response, 400, {'error': 'invalid_leave_pay_policy'});
      }
      return true;
    }
    if (companyCalendar) {
      if (request.method != 'GET') {
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      }
      final status = request.uri.queryParameters['status'] ?? 'all';
      final rawStarts = request.uri.queryParameters['from'];
      final rawEnds = request.uri.queryParameters['to'];
      final rawDay = request.uri.queryParameters['day'];
      final page = int.tryParse(request.uri.queryParameters['page'] ?? '1');
      final pageSize = int.tryParse(
        request.uri.queryParameters['page_size'] ?? '50',
      );
      if (!{'all', 'pending', 'approved'}.contains(status) ||
          rawStarts == null ||
          rawEnds == null ||
          page == null ||
          page < 1 ||
          page > 10000 ||
          pageSize == null ||
          pageSize < 1 ||
          pageSize > 100) {
        jsonReply(request.response, 400, {'error': 'invalid_leave_calendar'});
        return true;
      }
      try {
        final starts = _date(rawStarts, 'calendar start date');
        final ends = _date(rawEnds, 'calendar end date');
        final startDate = DateTime.parse(starts);
        final expectedEnd = DateTime(
          startDate.year,
          startDate.month + 1,
          0,
        ).toIso8601String().substring(0, 10);
        final selectedDay = rawDay == null
            ? null
            : _date(rawDay, 'calendar day');
        if (startDate.day != 1 ||
            ends != expectedEnd ||
            selectedDay != null &&
                (selectedDay.compareTo(starts) < 0 ||
                    selectedDay.compareTo(ends) > 0)) {
          jsonReply(request.response, 400, {'error': 'invalid_leave_calendar'});
          return true;
        }
        final token = bearerToken(request);
        final actor = token == null ? null : await store.sessionUser(token);
        if (actor == null) {
          jsonReply(request.response, 401, {'error': 'unauthorized'});
          return true;
        }
        jsonReply(
          request.response,
          200,
          await leaves.companyCalendar(
            actor: actor,
            company: company,
            startsOn: starts,
            endsOn: ends,
            day: selectedDay,
            status: status,
            page: page,
            pageSize: pageSize,
          ),
        );
      } on FormatException {
        jsonReply(request.response, 400, {'error': 'invalid_leave_calendar'});
      } on OperationDenied {
        jsonReply(request.response, 403, {'error': 'forbidden'});
      } on OperationConflict {
        jsonReply(request.response, 409, {'error': 'employee_conflict'});
      }
      return true;
    }
    if (companyQueue) {
      if (request.method != 'GET') {
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      }
      final status = request.uri.queryParameters['status'] ?? 'pending';
      final page = int.tryParse(request.uri.queryParameters['page'] ?? '1');
      final pageSize = int.tryParse(
        request.uri.queryParameters['page_size'] ?? '50',
      );
      if (!_statuses.contains(status) ||
          page == null ||
          page < 1 ||
          page > 10000 ||
          pageSize == null ||
          pageSize < 1 ||
          pageSize > 100) {
        jsonReply(request.response, 400, {'error': 'invalid_leave_filter'});
        return true;
      }
      try {
        final token = bearerToken(request);
        final actor = token == null ? null : await store.sessionUser(token);
        if (actor == null) {
          jsonReply(request.response, 401, {'error': 'unauthorized'});
          return true;
        }
        jsonReply(
          request.response,
          200,
          await leaves.companyQueue(
            actor: actor,
            company: company,
            status: status,
            page: page,
            pageSize: pageSize,
          ),
        );
      } on OperationDenied {
        jsonReply(request.response, 403, {'error': 'forbidden'});
      }
      return true;
    }
    final employee = match!.group(2)!.toLowerCase();
    final leave = match.group(3)?.toLowerCase();
    final action = match.group(4)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && leave == null) {
        jsonReply(request.response, 200, {
          'leaves': await leaves.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && leave == null) {
        final body = await _body(request);
        final type = body['leave_type'];
        if (type is! String || !_types.contains(type)) {
          throw const FormatException('Invalid leave type');
        }
        final starts = _date(body['starts_on'], 'start date');
        final ends = _date(body['ends_on'], 'end date');
        if (ends.compareTo(starts) < 0) {
          throw const FormatException('Invalid leave date order');
        }
        final details = _details(
          body['details'],
          compensatory: type == 'compensatory',
        );
        final created = await leaves.request(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          leaveType: type,
          startsOn: starts,
          endsOn: ends,
          details: details,
          requestedMinutes: type == 'compensatory'
              ? details['requested_minutes'] as int
              : null,
        );
        jsonReply(request.response, 201, {'leave': created});
        return true;
      }
      if (request.method == 'PATCH' && leave != null && action == 'status') {
        final body = await _body(request);
        final status = body['status'];
        if (status is! String || !{'approved', 'rejected'}.contains(status)) {
          throw const FormatException('Invalid leave status');
        }
        final changed = await leaves.decide(
          actor: actor,
          company: company,
          employee: employee,
          leave: leave,
          operation: operationId(request),
          version: expectedVersion(request),
          status: status,
        );
        jsonReply(request.response, 200, {'leave': changed});
        return true;
      }
      if (request.method == 'POST' && leave != null && action == 'cancel') {
        if (request.uri.hasQuery) {
          throw const FormatException('Invalid leave cancellation query');
        }
        final operation = operationId(request);
        final version = expectedVersion(request);
        final body = await _body(request);
        final effectiveOn = body['effective_on'];
        final reason = body['reason'];
        if (body.length != 2 || effectiveOn is! String || reason is! String) {
          throw const FormatException('Invalid leave cancellation');
        }
        final changed = await leaves.cancel(
          actor: actor,
          company: company,
          employee: employee,
          leave: leave,
          operation: operation,
          version: version,
          effectiveOn: effectiveOn,
          reason: reason,
        );
        jsonReply(request.response, 200, {'leave': changed});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on FormatException {
      jsonReply(request.response, 400, {
        'error': action == 'cancel'
            ? 'invalid_leave_cancellation'
            : 'invalid_leave',
      });
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on LeaveBalanceUnresolved {
      jsonReply(request.response, 409, {
        'error': 'unresolved_leave_balance_policy',
      });
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501' when action == 'cancel':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {
            'error': action == 'cancel'
                ? 'invalid_leave_cancellation'
                : 'invalid_leave',
          });
        default:
          rethrow;
      }
    }
    return true;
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

  Map<String, dynamic> _details(
    Object? value, {
    bool compensatory = false,
  }) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid leave details');
    }
    final note = value['note'] ?? '';
    final requestedMinutes = value['requested_minutes'];
    if (note is! String || note.trim().length > 1000 ||
        value.keys.any((key) => compensatory
            ? !{'note', 'requested_minutes'}.contains(key)
            : key != 'note') ||
        (compensatory &&
            (requestedMinutes is! int || requestedMinutes < 1 ||
                requestedMinutes > 2147483647)) ||
        (!compensatory && requestedMinutes != null)) {
      throw const FormatException('Invalid leave note');
    }
    return {
      'note': note.trim(),
      if (compensatory) 'requested_minutes': requestedMinutes,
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
      throw const FormatException('Invalid leave request');
    }
    return body;
  }
}

