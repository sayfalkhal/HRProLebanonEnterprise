import 'dart:io';

import 'package:test/test.dart';

void main() {
  late String calculatorSource;
  late String formulaEngineSource;

  setUpAll(() {
    calculatorSource = File.fromUri(
      Platform.script.resolve('../lib/src/application/payroll_calculator.dart'),
    ).readAsStringSync();
    formulaEngineSource = File.fromUri(
      Platform.script.resolve(
        '../lib/src/application/payroll_formula_engine.dart',
      ),
    ).readAsStringSync();
  });

  test('paid leave earnings require approved leave and an explicit policy', () {
    final function = _functionSource(
      calculatorSource,
      'calculateApprovedLeaveEarning',
    );

    expect(function.signature, contains('required String status'));
    expect(function.signature, contains('required int unitsInPayrollPeriod'));
    expect(function.signature, contains('required LeavePayPolicy policy'));
    expect(function.body, contains('policy.validate()'));
    expect(function.body, contains("status != 'approved'"));
    expect(function.body, contains('policy.leaveType'));
    expect(function.body, contains('policy.paidBasisPoints'));
    expect(function.body, contains('policy.unitsPerPayrollPeriod'));
    expect(function.body, contains('unitsInPayrollPeriod > 0'));

    expect(function.body, contains('BigInt.from(baseSalaryMinor)'));
    expect(function.body, contains('BigInt.from(unitsInPayrollPeriod)'));
    expect(function.body, contains('BigInt.from(policy.paidBasisPoints)'));
    expect(function.body, contains('BigInt.from(10000)'));
    expect(
      function.body,
      matches(
        RegExp(
          r'\(\s*numerator\s*\*\s*BigInt\.two\s*\+\s*denominator\s*\)\s*~/\s*\(\s*denominator\s*\*\s*BigInt\.two\s*\)',
        ),
      ),
    );
    expect(
      function.body,
      matches(
        RegExp(
          r'denominator\s*=\s*BigInt\.from\(10000\)\s*\*\s*BigInt\.from\(policy\.unitsPerPayrollPeriod\)',
        ),
      ),
    );
    expect(function.body, contains('denominator * BigInt.two'));
    expect(function.body, contains('0x7fffffffffffffff'));
    expect(function.body, contains('kind: PayrollLineKind.earning'));
    expect(function.body, contains('currency: currency'));
    expect(function.body, contains("sourceKind: 'leave'"));

    // This path must use the caller's currency and explicit period units;
    // unrelated sourced tax conversion code remains outside this assertion.
    expect(function.body, isNot(contains('payrollTaxCurrencyToLbpMinor')));
    expect(function.body, isNot(matches(RegExp(r'\b(?:double|toDouble)\b'))));
    expect(function.body, isNot(contains('??')));
  });

  test('payroll aggregation keeps currencies separate and bounds exact totals', () {
    final aggregation = _functionSource(calculatorSource, 'calculatePayroll');
    final checkedTotals = _functionSource(
      calculatorSource,
      '_checkedCurrencyTotals',
    );

    expect(aggregation.signature, contains('List<PayrollLine> lines'));
    expect(aggregation.body, contains('<String, BigInt>{}'));
    expect(aggregation.body, contains('BigInt.from(line.amountMinor)'));
    expect(aggregation.body, contains('BigInt.from(maxInt)'));
    expect(aggregation.body, contains('line.currency'));
    expect(aggregation.body, contains('earnings.keys'));
    expect(aggregation.body, contains('deductions.keys'));
    expect(aggregation.body, contains('currency: _checkedCurrencyTotals('));
    expect(aggregation.body, isNot(contains('payrollTaxCurrencyToLbpMinor')));

    expect(checkedTotals.signature, contains('BigInt earnings'));
    expect(checkedTotals.signature, contains('BigInt deductions'));
    expect(checkedTotals.body, contains('earnings > maxInt'));
    expect(checkedTotals.body, contains('deductions > maxInt'));
    expect(checkedTotals.body, contains('final net = earnings - deductions'));
    expect(checkedTotals.body, contains('net < -maxInt - BigInt.one'));
    expect(checkedTotals.body, contains('net > maxInt'));
  });

  test('the T058 formula evaluation boundary remains exact and available', () {
    expect(calculatorSource, contains("import 'payroll_formula_engine.dart';"));
    final function = _functionSource(
      calculatorSource,
      'evaluatePayrollFormulaLine',
    );

    expect(function.signature, contains('PayrollFormulaSnapshot snapshot'));
    expect(function.body, contains('snapshot.compile()'));
    expect(function.body, contains('compiled.evaluate(variables)'));
    expect(function.body, contains('BigInt.parse'));
    expect(function.body, contains('maxInt64'));
    expect(function.body, contains('currency: currency'));
    expect(function.body, isNot(contains('payrollTaxCurrencyToLbpMinor')));

    expect(formulaEngineSource, contains('final class PayrollFormulaSnapshot'));
    expect(formulaEngineSource, contains('final class PayrollCompiledFormula'));
    expect(
      formulaEngineSource,
      contains('BigInt evaluate(Map<String, BigInt> values)'),
    );
    expect(formulaEngineSource, contains('IntegerDivisionByZeroException'));
  });
}

({String signature, String body}) _functionSource(String source, String name) {
  final declaration = RegExp(
    '(?:^|\\n)(?:PayrollLine\\??|PayrollRunSummary|PayrollCurrencyTotals|void)\\s+'
    '${RegExp.escape(name)}\\s*\\(',
    multiLine: true,
  ).firstMatch(source);
  if (declaration == null) {
    throw StateError('Missing payroll function: $name');
  }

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
