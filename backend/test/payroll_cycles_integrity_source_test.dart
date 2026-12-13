import 'dart:io';

import 'package:hrpro_backend/src/data/payroll_runs.dart';
import 'package:test/test.dart';

void main() {
  void validate(String frequency, String start, String end) {
    validatePayrollPeriodDates(
      frequency: frequency,
      startsOn: start,
      endsOn: end,
    );
  }

  group('payroll period creation dates', () {
    test('monthly periods cover exactly one full calendar month', () {
      for (final (start, end) in [
        ('2024-02-01', '2024-02-29'),
        ('2000-02-01', '2000-02-29'),
        ('2100-02-01', '2100-02-28'),
        ('2026-04-01', '2026-04-30'),
        ('2026-12-01', '2026-12-31'),
      ]) {
        validate('monthly', start, end);
      }
      for (final (start, end) in [
        ('2024-02-01', '2024-02-28'),
        ('1900-02-01', '1900-02-29'),
        ('2026-02-01', '2026-02-29'),
        ('2026-04-01', '2026-04-31'),
        ('2026-04-02', '2026-04-30'),
        ('2026-04-01', '2026-05-31'),
      ]) {
        expect(() => validate('monthly', start, end), throwsFormatException);
      }
    });

    test('28_to_27 crosses exactly one calendar month', () {
      validate('28_to_27', '2024-02-28', '2024-03-27');
      validate('28_to_27', '2026-12-28', '2027-01-27');
      for (final (start, end) in [
        ('2026-12-27', '2027-01-27'),
        ('2026-12-28', '2027-01-28'),
        ('2026-12-28', '2027-02-27'),
      ]) {
        expect(() => validate('28_to_27', start, end), throwsFormatException);
      }
    });

    test('custom periods allow a single day and arbitrary ordered ranges', () {
      validate('custom', '2024-02-29', '2024-02-29');
      validate('custom', '2024-02-29', '2026-08-11');
    });

    test('rejects invalid dates, reversed ranges and unknown frequencies', () {
      for (final invalid in [
        '0000-01-01',
        '1900-02-29',
        '2100-02-29',
        '2026-02-30',
        '2026-04-31',
        '2026-00-01',
        '2026-1-02',
        '2026-01-02T00:00:00Z',
      ]) {
        expect(
          () => validate('custom', invalid, '9999-12-31'),
          throwsFormatException,
        );
        expect(
          () => validate('custom', '0001-01-01', invalid),
          throwsFormatException,
        );
      }
      expect(
        () => validate('custom', '2027-01-01', '2026-12-31'),
        throwsFormatException,
      );
      expect(
        () => validate('annual', '2026-01-01', '2026-12-31'),
        throwsFormatException,
      );
    });

    test('weekly, biweekly and semimonthly retain their creation rules', () {
      for (final frequency in ['weekly', 'biweekly', 'semimonthly']) {
        validate(frequency, '2026-03-10', '2026-03-12');
      }
    });
  });

  final payroll = File('lib/src/data/payroll_runs.dart').readAsStringSync();
  final create = payroll.substring(
    payroll.indexOf('Future<Map<String, dynamic>> createPeriod({'),
    payroll.indexOf('Future<List<Map<String, dynamic>>> runs({'),
  );

  test('create checks authority and locks the calendar before insertion', () {
    expect(create, contains('withinTransaction: transaction'));
    expect(create, contains("permission: 'employee.manage'"));
    expect(create, contains('isolationLevel: IsolationLevel.readCommitted'));
    final steps = [
      'await _requireSensitive(tx, company)',
      'validatePayrollPeriodDates(',
      'SELECT pg_advisory_xact_lock(hashtextextended(',
      "'payroll.period:' || CAST(@company AS uuid)::text",
      'final overlap = await tx.execute(',
      'if (overlap.isNotEmpty) throw const OperationConflict()',
      'INSERT INTO hr.payroll_period(',
      "'payroll.period_created'",
    ];
    var previous = -1;
    for (final step in steps) {
      final position = create.indexOf(step);
      expect(position, greaterThan(previous), reason: step);
      previous = position;
    }
  });

  test('locked and paid periods also block overlaps and duplicates', () {
    final overlap = create
        .split('final overlap = await tx.execute(')
        .last
        .split("'''")[1]
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    expect(
      overlap,
      'SELECT 1 FROM hr.payroll_period WHERE company_id=CAST(@company AS uuid) '
      'AND starts_on <= CAST(@ends AS date) AND ends_on >= CAST(@starts AS date) '
      'LIMIT 1',
    );
    expect(overlap, contains('starts_on <= CAST(@ends AS date)'));
    expect(overlap, contains('ends_on >= CAST(@starts AS date)'));
    expect(overlap, isNot(contains('status')));
    expect(overlap, isNot(contains('JOIN')));
    final mutatesPeriod = RegExp(
      r'\b(?:UPDATE|DELETE\s+FROM)\s+hr\.payroll_period\b',
      caseSensitive: false,
    );
    expect(payroll, isNot(matches(mutatesPeriod)));
  });

  test('the period request rejects a NUL in the period name', () {
    final request = File('lib/src/infrastructure/payroll_request.dart')
        .readAsStringSync();
    final createRequest = request.substring(
      request.indexOf("if (periodId == null && request.method == 'POST')"),
      request.indexOf('await payroll.createPeriod('),
    );
    expect(createRequest, contains(r"name.contains('\u0000')"));
    expect(
      createRequest,
      contains("throw const FormatException('Invalid payroll period')"),
    );
  });
}
