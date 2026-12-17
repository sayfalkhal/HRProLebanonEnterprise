import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final request =
      File('lib/src/infrastructure/attendance_request.dart').readAsStringSync();
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();
  final overtimeDecisionRoute = _section(
    request,
    "if (segments.length == 3 &&\n          segments[0] == 'overtime'",
    "if (segments.length == 3 &&\n          segments[0] == 'unmapped'",
  );
  final decideOvertime = _section(
    attendance,
    'Future<Map<String, dynamic>> decideOvertime({',
    'Future<Map<String, dynamic>> corrections({',
  );
  final payrollProjection = _section(
    attendance,
    'final compensatoryLeaveEntitlements = <Map<String, dynamic>>[];',
    'var dailyFullWorkDays = 0;',
  );
  final leaveBranch = _section(
    payrollProjection,
    "if (settlementMethod == 'compensatoryLeave' ||",
    'final reason = await cipher.decrypt(',
  );
  final cashBranch = _section(
    payrollProjection,
    'final reason = await cipher.decrypt(',
    'if (approvedForDay > candidate)',
  );

  group('T054 compensatory leave integrity source contract (NOT RUN)', () {
    test('API accepts only the explicit approved settlement choices', () {
      expect(overtimeDecisionRoute, contains("body['settlement_method']"));
      expect(overtimeDecisionRoute, contains("final settlementMethod = decision == 'approved'"));
      expect(overtimeDecisionRoute, contains(": 'cash'\n            : null;"));
      expect(
        overtimeDecisionRoute,
        contains("{'cash', 'compensatory_leave'}.contains(settlementMethod)"),
      );
      expect(
        overtimeDecisionRoute,
        contains("body.containsKey('settlement_method')"),
      );
      expect(
        overtimeDecisionRoute,
        contains('settlementMethod: settlementMethod as String?'),
      );
      expect(request, contains('final token = bearerToken(request);'));
    });

    test('rejection cannot carry minutes or any settlement field', () {
      expect(
        overtimeDecisionRoute,
        contains("(decision == 'rejected' && rawMinutes != null)"),
      );
      expect(
        overtimeDecisionRoute,
        contains("decision == 'rejected' && body.containsKey('settlement_method')"),
      );
      expect(decideOvertime, contains('decision == \'rejected\' && settlementMethod != null'));
    });

    test('approval preserves exact approved minutes and chooses one method per request', () {
      expect(
        overtimeDecisionRoute,
        contains("rawMinutes < 1 || rawMinutes > 2880"),
      );
      expect(
        overtimeDecisionRoute,
        contains('approvedMinutes: rawMinutes as int?'),
      );
      expect(decideOvertime, contains('approvedMinutes > requestedMinutes'));
      expect(decideOvertime, contains('approvedMinutes > currentPotential'));
      expect(decideOvertime, contains("SELECT id FROM hr.attendance_overtime_decision"));
      expect(
        decideOvertime,
        contains('request_id=CAST(@request AS uuid)'),
      );
      expect(decideOvertime, contains('if (existing.isNotEmpty) throw const OperationConflict()'));
      expect(decideOvertime, contains('approved_minutes'));
      expect(decideOvertime, contains("'settlement_method': normalizedSettlementMethod"));
      expect(
        decideOvertime,
        contains("'compensatory_leave_minutes': approvedMinutes"),
      );
      expect(
        decideOvertime,
        contains("'compensatory_leave_minutes': approvedMinutes"),
      );
    });

    test('cash payroll minutes and leave entitlement remain exclusive', () {
      expect(leaveBranch, contains('compensatoryLeaveEntitlements.add({'));
      expect(
        RegExp(r'compensatoryLeaveEntitlements\.add\(\{').allMatches(leaveBranch).length,
        1,
      );
      expect(leaveBranch, contains("'request_id': requestId"));
      expect(leaveBranch, contains("'minutes': approvedMinutes"));
      expect(leaveBranch, contains("'compensatory_leave_minutes': approvedMinutes"));
      expect(leaveBranch, contains('continue;'));
      expect(leaveBranch, contains('compensatoryLeaveMinutes is! int'));
      expect(leaveBranch, contains('compensatoryLeaveMinutes != approvedMinutes'));
      expect(leaveBranch, contains('invalidOvertimeSnapshot = true;\n              continue;'));
      expect(payrollProjection, contains("settlementMethod != 'cash'"));
      expect(decideOvertime, contains("'settlement_method': settlement!.choice.apiValue"));
      expect(cashBranch, contains('approvedOvertime.add({'));
      expect(cashBranch, contains("'request_id': requestId"));
      expect(cashBranch, contains("'factor_basis_points': factor"));
      expect(payrollProjection, contains("..['approved_overtime'] = approvedOvertime"));
      expect(
        payrollProjection,
        contains("..['compensatory_leave_entitlements'] =\n            compensatoryLeaveEntitlements"),
      );
      expect(
        decideOvertime,
        contains("weightedApprovedMinutes = overtimeDecimal(approvedMinutes * factor)"),
      );
      expect(
        decideOvertime,
        contains("if (normalizedSettlementMethod == 'compensatory_leave')"),
      );
      expect(
        decideOvertime,
        contains("'weighted_approved_minutes': weightedApprovedMinutes"),
      );
    });

    test('request list rejects inconsistent settlement projections', () {
      expect(attendance, contains("final storedLeaveMinutes = decisionReason?['compensatory_leave_minutes']"));
      expect(attendance, contains('storedLeaveMinutes is int && storedLeaveMinutes == approvedMinutes'));
      expect(attendance, contains("storedSettlementMethod == 'cash') && storedLeaveMinutes == null"));
    });

    test('rest day and applicable holiday approvals use reviewable minutes', () {
      expect(
        decideOvertime,
        contains("'scheduled',\n              'holiday_workday',\n              'day_off',\n              'holiday',"),
      );
      expect(decideOvertime, contains("day['overtime_reviewable_minutes'] as int"));
      expect(decideOvertime, contains('approvedMinutes > currentPotential'));
      expect(decideOvertime, contains('day[\'minimum_overtime_minutes\'] is! int'));
    });

    test('authorization, open-period protection, idempotency and audit remain in force', () {
      expect(decideOvertime, contains("permission: 'employee.manage'"));
      expect(
        decideOvertime,
        contains("scopePermissions: const ['employee.manage', 'employee.read_sensitive']"),
      );
      expect(decideOvertime, contains('_resolveOvertimeScope(tx, company, request)'));
      expect(decideOvertime, contains('requireActiveBranches: true'));
      expect(decideOvertime, contains('canonicalInput: jsonEncode(['));
      expect(decideOvertime, contains("settlementMethod ?? 'cash'"));
      expect(decideOvertime, contains('_requireOpenPeriodForEmployee('));
      expect(decideOvertime, contains('FOR UPDATE'));
      expect(decideOvertime, contains('INSERT INTO hr.attendance_overtime_decision('));
      expect(decideOvertime, contains("'attendance.overtime_decided'"));
      expect(decideOvertime, contains('await _audit('));
    });

    test('compensatory entitlement does not call the leave balance engine or infer a rate', () {
      expect(decideOvertime, isNot(contains('leaveBalance')));
      expect(decideOvertime, isNot(contains('employee_leave_balance')));
      expect(payrollProjection, isNot(contains('leaveBalance')));
      expect(leaveBranch, isNot(contains('overtimeDecimal(')));
      expect(leaveBranch, isNot(contains('factor_basis_points')));
    });
  });

  group('T056 compensatory leave integration guards (NOT RUN)', () {
    test('cash and leave aliases reject any mismatched stored leave minutes', () {
      final settlementProjection = _section(
        attendance,
        'final storedSettlementMethod =',
        "'decided_by': row[12]",
      );
      expect(settlementProjection, contains("storedSettlementMethod == 'cash'"));
      expect(settlementProjection, contains("storedSettlementMethod == 'financial'"));
      expect(
        settlementProjection,
        contains("storedSettlementMethod == 'compensatory_leave'"),
      );
      expect(
        settlementProjection,
        contains("storedSettlementMethod == 'compensatoryLeave'"),
      );
      expect(
        settlementProjection,
        contains('storedLeaveMinutes == approvedMinutes'),
      );
      expect(
        settlementProjection,
        contains('storedLeaveMinutes == null'),
      );
      expect(
        settlementProjection,
        contains('invalidOvertimeSnapshot'),
      );
      expect(
        leaveBranch,
        contains("'request_id': requestId"),
      );
      expect(
        leaveBranch,
        contains("'overtime_decision_id': request[7]"),
      );
      expect(leaveBranch, contains("'company_id': company"));
      expect(leaveBranch, contains("'employee_id': employee[0]"));
      expect(payrollProjection, contains('d.id::text,d.reason_ciphertext'));
      expect(
        payrollProjection,
        contains('request[8] as List<int>'),
      );
      expect(payrollProjection, contains("'overtime_decision_id': request[7]"));
      expect(decideOvertime, contains("'decision_id': id"));
      expect(decideOvertime, contains("'id': request"));
      expect(
        decideOvertime,
        contains("'compensatory_leave_credit_state': 'pending'"),
      );
    });

    test('decision remains bound to the same company, request, and employee', () {
      expect(
        decideOvertime,
        contains('WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)'),
      );
      expect(
        decideOvertime,
        contains('SELECT employee_id::text,work_date::text,requested_minutes'),
      );
      expect(
        decideOvertime,
        contains('resolveScopeBranches: (tx) => _resolveOvertimeScope(tx, company, request)'),
      );
      expect(
        decideOvertime,
        contains('scopePermissions: const [\'employee.manage\', \'employee.read_sensitive\']'),
      );
      expect(decideOvertime, contains('requireActiveBranches: true'));
      expect(decideOvertime, contains('request_id=CAST(@request AS uuid)'));
    });

    test('preparation contract has no leave ledger writer or payroll side effect', () {
      final contract = File(
        'lib/src/application/compensatory_leave_credit_contract.dart',
      ).readAsStringSync();
      expect(contract, contains('overtimeDecisionId'));
      expect(contract, contains('companyId'));
      expect(contract, contains('employeeId'));
      expect(contract, contains('idempotencyKey'));
      expect(contract, contains('approvedMinutes'));
      expect(contract, contains('compensatoryLeaveMinutes'));
      expect(contract, isNot(contains('EmployeeLeaveBalanceEngine')));
      expect(contract, isNot(contains('employee_leave_balance')));
      expect(contract, isNot(contains('payroll_runs')));
      expect(contract, isNot(contains('INSERT INTO')));
      expect(contract, isNot(contains('runTx(')));
      expect(contract, isNot(contains('pool.execute')));
    });
  });
}

