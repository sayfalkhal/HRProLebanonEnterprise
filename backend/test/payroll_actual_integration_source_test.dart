import 'dart:io';

import 'package:test/test.dart';

void main() {
  late String payrollSource;
  late String calculatorSource;
  late String leaveSource;

  setUpAll(() {
    payrollSource = File.fromUri(
      Platform.script.resolve('../lib/src/data/payroll_runs.dart'),
    ).readAsStringSync();
    calculatorSource = File.fromUri(
      Platform.script.resolve('../lib/src/application/payroll_calculator.dart'),
    ).readAsStringSync();
    leaveSource = File.fromUri(
      Platform.script.resolve('../lib/src/data/employee_leaves.dart'),
    ).readAsStringSync();
  });

  test('payroll run emits paid leave earnings only from approved leave', () {
    final calculation = _methodBody(payrollSource, 'calculateDraftRun');
    final paidLeave = _methodBody(payrollSource, '_addApprovedLeavePayroll');
    final calculator = _functionSource(
      calculatorSource,
      'calculateApprovedLeaveEarning',
    );

    expect(calculation, contains('_addApprovedLeavePayroll('));
    expect(paidLeave, contains('calculateApprovedLeaveEarning('));
    expect(paidLeave, contains("status: 'approved'"));
    expect(paidLeave, contains("AND status='approved'"));
    expect(paidLeave, contains("'earning'"));
    expect(paidLeave, contains("'leave'"));
    expect(calculator.body, contains("status != 'approved'"));
    expect(calculator.body, contains("sourceKind: 'leave'"));
    expect(calculator.body, contains("code: 'paid_leave_\$leaveType'"));
  });

  test('paid leave is offset from the ordinary base earning', () {
    final calculation = _methodBody(payrollSource, 'calculateDraftRun');
    final paidLeave = _methodBody(payrollSource, '_addApprovedLeavePayroll');

    expect(calculation, contains('_addApprovedLeavePayroll('));
    expect(calculation, contains('offsetByCurrency'));
    expect(calculation, contains('final baseSalaryMinor = salaryMinor -'));
    expect(
      paidLeave,
      contains('offsetByCurrency'),
      reason: 'The offset must remain scoped to its currency.',
    );
    expect(paidLeave, contains('line.amountMinor'));
    expect(paidLeave, contains("'paid_leave_earning_exceeds_base_salary'"));
    expect(paidLeave, contains("'hourly_leave_amount_exceeds_limit'"));
    expect(paidLeave, contains("'approved_leave_amount_exceeds_limit'"));
  });

  test('recalculation rereads approved leave and clears stale employee lines', () {
    final calculation = _methodBody(payrollSource, 'calculateDraftRun');
    final decision = _methodBody(leaveSource, 'decide');
    final leaveFetch = _between(
      payrollSource,
      "SELECT id::text,leave_type,starts_on::text,ends_on::text\n        FROM hr.employee_leave",
      "ORDER BY starts_on,ends_on,id",
    );

    expect(calculation, contains('hr.delete_payroll_employee_calculation'));
    expect(calculation, contains('_addApprovedLeavePayroll('));
    expect(leaveFetch, contains("status='approved'"));
    expect(leaveFetch, contains('starts_on<=CAST(@ends AS date)'));
    expect(leaveFetch, contains('ends_on>=CAST(@starts AS date)'));
    expect(decision, contains("!{'approved', 'rejected'}.contains(status)"));
    expect(decision, contains("rows.single[3] != 'pending'"));
  });

  test('absence deduction uses the attendance snapshot and explicit policy', () {
    final absence = _methodBody(payrollSource, '_addAbsenceDeduction');
    expect(absence, contains("attendanceTotals['unjustified_absence_days']"));
    expect(absence, contains("'absence_deduction_policy_required'"));
    expect(absence, contains('calculateAbsenceDeduction('));
    expect(absence, contains('attendancePeriodId: attendancePeriodId'));
    expect(absence, contains('if (attendanceTotals is! Map<String, dynamic>)'));
    expect(payrollSource, contains('proratedPayrollAmountMinor('));
  });

  test('monthly, daily, and hourly pay bases remain explicit', () {
    final calculation = _methodBody(payrollSource, 'calculateDraftRun');

    expect(calculation, contains("payFrequency == 'monthly'"));
    expect(calculation, contains("payFrequency == 'daily'"));
    expect(calculation, contains("payFrequency == 'hourly'"));
    expect(calculation, contains('_addApprovedLeavePayroll('));
    expect(calculation, contains('salaryMinor'));
    expect(calculation, contains('baseSalaryMinor'));
    expect(calculation, contains('parsedSalary'));
    expect(calculation, contains('dailyPayrollEarningsMinor('));
    expect(calculation, contains('hourlyPayrollEarningsMinor('));
    final paidLeave = _methodBody(payrollSource, '_addApprovedLeavePayroll');
    expect(paidLeave, contains("payBasis == 'daily'"));
    expect(paidLeave, contains('BigInt.from(configuredAmount)'));
    expect(paidLeave, contains("'hourly_leave_schedule_minutes_required'"));
  });

  test('weekly and biweekly pay retains unpaid leave deductions only', () {
    final calculation = _methodBody(payrollSource, 'calculateDraftRun');
    final paidLeave = _methodBody(payrollSource, '_addApprovedLeavePayroll');

    expect(calculation, contains(": 'period'"));
    expect(calculation, contains('salaryFrequency: payFrequency'));
    expect(calculatorSource, contains("'weekly'"));
    expect(calculatorSource, contains("'biweekly'"));
    expect(paidLeave, contains("payBasis == 'monthly' || payBasis == 'period'"));
    expect(paidLeave, contains('calculateApprovedLeaveDeduction('));
    expect(paidLeave, contains('final supportsPaidLeaveEarning ='));
    expect(
      paidLeave,
      matches(
        RegExp(
          r"final supportsPaidLeaveEarning = \{\s*'monthly',\s*'daily',\s*'hourly',\s*\}\.contains\(payBasis\);",
        ),
      ),
      reason: 'The new paid-earning line is limited to supported salary bases.',
    );
  });

  test('paid leave amounts stay currency-specific and int64-bounded', () {
    final calculator = _functionSource(
      calculatorSource,
      'calculateApprovedLeaveEarning',
    );
    final totals = _functionSource(calculatorSource, 'calculatePayroll');

    expect(calculator.signature, contains('required String currency'));
    expect(calculator.body, contains("RegExp(r'^[A-Z]{3}$')"));
    expect(calculator.body, contains('BigInt.from(baseSalaryMinor)'));
    expect(calculator.body, contains('BigInt.from(unitsInPayrollPeriod)'));
    expect(calculator.body, contains('policy.unitsPerPayrollPeriod'));
    expect(calculator.body, contains('0x7fffffffffffffff'));
    expect(calculator.body, contains('amountMinor: roundedMinor.toInt()'));
    expect(totals.body, contains('line.currency'));
    expect(totals.body, contains('BigInt.from(line.amountMinor)'));
    expect(totals.body, isNot(contains('payrollTaxCurrencyToLbpMinor')));
  });
}

String _between(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

String _methodBody(String source, String name) {
  final nameStart = source.lastIndexOf('$name(');
  if (nameStart < 0) throw StateError('Missing payroll method: $name');
  final openParen = source.indexOf('(', nameStart + name.length);
  final closeParen = _matchingDelimiter(source, openParen, '(', ')');
  final bodyStart = source.indexOf('{', closeParen + 1);
  if (bodyStart < 0) throw StateError('Missing body for payroll method: $name');
  final bodyEnd = _matchingDelimiter(source, bodyStart, '{', '}');
  return source.substring(bodyStart + 1, bodyEnd);
}

({String signature, String body}) _functionSource(String source, String name) {
  final declaration = RegExp(
    '(?:^|\\n)(?:PayrollLine\\??|PayrollRunSummary|PayrollCurrencyTotals|void)\\s+'
    '${RegExp.escape(name)}\\s*\\(',
    multiLine: true,
  ).firstMatch(source);
  if (declaration == null) throw StateError('Missing payroll function: $name');

  final nameStart = source.indexOf(name, declaration.start);
  final openParen = source.indexOf('(', nameStart + name.length);
  final closeParen = _matchingDelimiter(source, openParen, '(', ')');
  var bodyStart = closeParen + 1;
  while (bodyStart < source.length && source[bodyStart].trim().isEmpty) {
    bodyStart++;
  }
  if (bodyStart >= source.length || source[bodyStart] != '{') {
    throw StateError('Missing body for payroll function: $name');
  }
  final bodyEnd = _matchingDelimiter(source, bodyStart, '{', '}');
  return (
    signature: source.substring(nameStart, bodyStart).trim(),
    body: source.substring(bodyStart + 1, bodyEnd),
  );
}

int _matchingDelimiter(String source, int start, String open, String close) {
  var depth = 0;
  var index = start;
  while (index < source.length) {
    final current = source[index];
    if (current == '/' && index + 1 < source.length) {
      final next = source[index + 1];
      if (next == '/') {
        index = _afterLineComment(source, index + 2);
        continue;
      }
      if (next == '*') {
        index = _afterBlockComment(source, index + 2);
        continue;
      }
    }
    if (current == "'" || current == '"') {
      index = _afterString(source, index, current);
      continue;
    }
    if (current == open) depth++;
    if (current == close) {
      depth--;
      if (depth == 0) return index;
    }
    index++;
  }
  throw StateError('Unbalanced $open$close in payroll source');
}

int _afterLineComment(String source, int index) {
  while (index < source.length && source[index] != '\n') {
    index++;
  }
  return index;
}

int _afterBlockComment(String source, int index) {
  while (index + 1 < source.length) {
    if (source[index] == '*' && source[index + 1] == '/') return index + 2;
    index++;
  }
  return source.length;
}

int _afterString(String source, int index, String quote) {
  final triple = index + 2 < source.length &&
      source[index + 1] == quote &&
      source[index + 2] == quote;
  final delimiter = triple ? '$quote$quote$quote' : quote;
  index += delimiter.length;
  while (index < source.length) {
    if (source[index].codeUnitAt(0) == 92) {
      index += 2;
      continue;
    }
    if (source.startsWith(delimiter, index)) return index + delimiter.length;
    index++;
  }
  return source.length;
}
