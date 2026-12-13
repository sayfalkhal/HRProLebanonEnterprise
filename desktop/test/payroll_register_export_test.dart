import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/payroll_register_export.dart';

void main() {
  const employees = [
    {
      'id': 'employee-1',
      'employee_no': 'EMP-001',
      'name_ar': 'موظف اختبار',
      'name_en': ' =HYPERLINK("bad")',
      'name_fr': 'Employé, test',
    },
    {
      'id': 'employee-2',
      'employee_no': 'EMP-002',
      'name_ar': 'موظف ثان',
      'name_en': 'Second Employee',
      'name_fr': 'Deuxième salarié',
    },
  ];

  const lines = [
    {
      'employee_id': 'employee-1',
      'kind': 'earning',
      'currency': 'USD',
      'amount_minor': '250000',
    },
    {
      'employee_id': 'employee-1',
      'kind': 'deduction',
      'currency': 'USD',
      'amount_minor': '25000',
    },
    {
      'employee_id': 'employee-1',
      'kind': 'employer_contribution',
      'currency': 'USD',
      'amount_minor': '12000',
    },
    {
      'employee_id': 'employee-1',
      'kind': 'earning',
      'currency': 'LBP',
      'amount_minor': '7500000',
    },
    {
      'employee_id': 'employee-2',
      'kind': 'earning',
      'currency': 'USD',
      'amount_minor': '0',
    },
  ];

  test('aggregates by employee and currency without employer-only lines', () {
    final rows = PayrollRegisterExport.rows(
      employees: employees,
      lines: lines,
      locale: 'en',
    );
    expect(rows, hasLength(2));
    expect(rows[0].employeeNo, 'EMP-001');
    expect(rows[0].currency, 'LBP');
    expect(rows[0].earningsMinor, BigInt.from(7500000));
    expect(rows[0].deductionsMinor, BigInt.zero);
    final usd = rows.singleWhere((row) => row.currency == 'USD');
    expect(usd.earningsMinor, BigInt.from(250000));
    expect(usd.deductionsMinor, BigInt.from(25000));
    expect(usd.netMinor, BigInt.from(225000));
  });

  test('exports finalized register as UTF-8 CSV with safe exact amounts', () {
    final rows = PayrollRegisterExport.rows(
      employees: employees,
      lines: lines,
      locale: 'en',
    );
    final bytes = PayrollRegisterExport.csv(
      run: {
        'status': 'locked',
        'starts_on': '2029-03-01',
        'ends_on': '2029-03-31',
      },
      rows: rows,
      locale: 'en',
    );
    final csv = utf8.decode(bytes);
    expect(bytes.take(3), [0xef, 0xbb, 0xbf]);
    expect(csv, contains('Employee number,Employee name'));
    expect(csv, contains("'=HYPERLINK"));
    expect(csv, contains('EMP-001'));
    expect(csv, contains('2500.00,250.00,2250.00'));
    expect(csv, contains('LBP,75000.00,0.00,75000.00'));
    expect(csv, isNot(contains('120.00')));
  });

  test('refuses export before approval', () {
    final rows = PayrollRegisterExport.rows(
      employees: employees,
      lines: lines,
      locale: 'en',
    );
    expect(
      () => PayrollRegisterExport.csv(
        run: {'status': 'calculation'},
        rows: rows,
        locale: 'en',
      ),
      throwsStateError,
    );
  });
}
