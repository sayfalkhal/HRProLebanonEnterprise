import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/presentation/payroll_run_comparison.dart';

void main() {
  test('compares employee totals per currency without conversion', () {
    final before = {
      'run': {'status': 'locked'},
      'issues': <Object>[],
      'lines': [
        {
          'employee_id': 'employee-1',
          'employee_no': 'E-1',
          'currency': 'USD',
          'kind': 'earning',
          'code': 'base_salary',
          'amount_minor': '100000',
        },
        {
          'employee_id': 'employee-1',
          'employee_no': 'E-1',
          'currency': 'USD',
          'kind': 'earning',
          'code': 'overtime',
          'amount_minor': '5000',
        },
        {
          'employee_id': 'employee-1',
          'employee_no': 'E-1',
          'currency': 'USD',
          'kind': 'deduction',
          'code': 'income_tax',
          'amount_minor': '3000',
        },
        {
          'employee_id': 'employee-2',
          'employee_no': 'E-2',
          'currency': 'LBP',
          'kind': 'earning',
          'code': 'daily_base_salary',
          'amount_minor': '500000',
        },
      ],
    };
    final after = {
      'run': {'status': 'paid'},
      'issues': <Object>[],
      'lines': [
        {
          'employee_id': 'employee-1',
          'employee_no': 'E-1',
          'currency': 'USD',
          'kind': 'earning',
          'code': 'base_salary',
          'amount_minor': '110000',
        },
        {
          'employee_id': 'employee-1',
          'employee_no': 'E-1',
          'currency': 'USD',
          'kind': 'earning',
          'code': 'bonus',
          'amount_minor': '10000',
        },
        {
          'employee_id': 'employee-1',
          'employee_no': 'E-1',
          'currency': 'USD',
          'kind': 'deduction',
          'code': 'income_tax',
          'amount_minor': '3300',
        },
        {
          'employee_id': 'employee-2',
          'employee_no': 'E-2',
          'currency': 'LBP',
          'kind': 'earning',
          'code': 'hourly_base_salary',
          'amount_minor': '700000',
        },
      ],
    };

    final rows = comparePayrollRunDetails(before, after);
    expect(rows, hasLength(2));
    final usd = rows.singleWhere((row) => row.currency == 'USD');
    expect(usd.employeeNo, 'E-1');
    expect(usd.baseBefore, BigInt.from(100000));
    expect(usd.baseAfter, BigInt.from(110000));
    expect(usd.earningsBefore, BigInt.from(105000));
    expect(usd.earningsAfter, BigInt.from(120000));
    expect(usd.deductionsAfter, BigInt.from(3300));
    expect(usd.netBefore, BigInt.from(102000));
    expect(usd.netAfter, BigInt.from(116700));
    final lbp = rows.singleWhere((row) => row.currency == 'LBP');
    expect(lbp.baseBefore, BigInt.from(500000));
    expect(lbp.baseAfter, BigInt.from(700000));
  });

  test('refuses incomplete or validation-failing runs', () {
    expect(
      () => comparePayrollRunDetails(
        {
          'run': {'status': 'draft'},
          'issues': [],
          'lines': [],
        },
        {
          'run': {'status': 'locked'},
          'issues': [],
          'lines': [],
        },
      ),
      throwsFormatException,
    );
    expect(
      () => comparePayrollRunDetails(
        {
          'run': {'status': 'validation'},
          'issues': [
            {'code': 'missing_salary'},
          ],
          'lines': [],
        },
        {
          'run': {'status': 'locked'},
          'issues': [],
          'lines': [],
        },
      ),
      throwsFormatException,
    );
  });

  testWidgets('comparison dialog shows period and per-currency changes', (
    tester,
  ) async {
    final rows = comparePayrollRunDetails(
      {
        'run': {'status': 'locked'},
        'issues': <Object>[],
        'lines': [
          {
            'employee_id': 'employee-1',
            'employee_no': 'E-1',
            'currency': 'USD',
            'kind': 'earning',
            'code': 'base_salary',
            'amount_minor': '100000',
          },
        ],
      },
      {
        'run': {'status': 'locked'},
        'issues': <Object>[],
        'lines': [
          {
            'employee_id': 'employee-1',
            'employee_no': 'E-1',
            'currency': 'USD',
            'kind': 'earning',
            'code': 'base_salary',
            'amount_minor': '110000',
          },
        ],
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => PayrollRunComparisonDialog(
                  beforeLabel: 'January',
                  afterLabel: 'February',
                  rows: rows,
                ),
              ),
              child: const Text('Compare'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Compare'));
    await tester.pumpAndSettle();
    expect(find.textContaining('January'), findsOneWidget);
    expect(find.text('E-1'), findsOneWidget);
    expect(find.text('USD'), findsOneWidget);
    expect(
      find.textContaining('1000.00 → 1100.00 (+100.00)'),
      findsNWidgets(3),
    );
  });
}
