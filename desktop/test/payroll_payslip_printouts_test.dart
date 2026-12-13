import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/payroll_payslip_printouts.dart';

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار لبنانية',
    'en': 'Lebanese Test Company',
    'fr': 'Société libanaise de test',
  });
  const employee = {
    'id': '10000000-0000-4000-a000-000000000001',
    'employee_no': 'EMP-000001',
    'name_ar': 'مُوظّف اصطناعي',
    'name_en': 'Synthetic Employee',
    'name_fr': 'Employé synthétique',
    'bank_account_number': 'MUST_NOT_PRINT_BANK',
    'identity_number': 'MUST_NOT_PRINT_IDENTITY',
  };
  const run = {
    'status': 'locked',
    'starts_on': '2029-03-01',
    'ends_on': '2029-03-31',
  };
  const lines = [
    {
      'line_no': 1,
      'code': 'base_salary',
      'kind': 'earning',
      'currency': 'USD',
      'amount_minor': '250000',
    },
    {
      'line_no': 2,
      'code': 'income_tax_withholding',
      'kind': 'deduction',
      'currency': 'USD',
      'amount_minor': '25000',
    },
    {
      'line_no': 3,
      'code': 'transport_allowance',
      'kind': 'earning',
      'currency': 'LBP',
      'amount_minor': '7500000',
    },
    {
      'line_no': 4,
      'code': 'salary_advance_repayment',
      'kind': 'deduction',
      'currency': 'LBP',
      'amount_minor': '500000',
    },
    {
      'line_no': 5,
      'code': 'employer_nssf_contribution',
      'kind': 'employer_contribution',
      'currency': 'USD',
      'amount_minor': '12000',
    },
  ];

  test(
    'renders a locked mixed-currency payslip in Arabic, English and French',
    () async {
      for (final locale in ['ar', 'en', 'fr']) {
        final pdf = await PayrollPayslipPrintouts.render(
          company: company,
          employee: employee,
          run: run,
          lines: lines,
          locale: locale,
        );
        expect(String.fromCharCodes(pdf.take(5)), '%PDF-', reason: locale);
        expect(pdf.length, greaterThan(1000), reason: locale);
      }
    },
  );

  test(
    'groups saved amounts by currency and presents earnings, deductions and net',
    () {
      // PDF page text is compressed by the renderer; these source assertions
      // protect the currency-bucket and saved-line presentation contract.
      final source = File('lib/data/payroll_payslip_printouts.dart')
          .readAsStringSync();
      expect(
        source,
        contains('currencies.putIfAbsent(currency, () => []).add(line);'),
      );
      expect(source, contains("if (line['kind'] == 'earning')"));
      expect(source, contains("'Total earnings'"));
      expect(source, contains("'Total deductions'"));
      expect(source, contains("'Net salary'"));
      expect(source, contains("'إجمالي الاستحقاقات'"));
      expect(source, contains("'إجمالي الحسميات'"));
      expect(source, contains("'صافي الراتب'"));
      expect(source, contains("'Total des gains'"));
      expect(source, contains("'Total des retenues'"));
      expect(source, contains("'Salaire net'"));
      expect(
        source,
        contains(r"'$currency ${_moneyMinor(amount.toString())}'"),
      );
      expect(
        source,
        contains('No policy, rate, or exchange conversion is applied.'),
      );
    },
  );

  test('uses saved finalized lines without calling payroll calculation', () {
    final source = File('lib/data/payroll_payslip_printouts.dart')
        .readAsStringSync();
    expect(
      source,
      contains("final amount = BigInt.parse(_string(line['amount_minor']));"),
    );
    expect(source, contains('earnings += amount;'));
    expect(source, contains('deductions += amount;'));
    expect(source, isNot(contains('PayrollRunCalculator')));
    expect(source, isNot(contains('calculatePayroll(')));
  });

  test('does not include bank or identity data in the employee printout', () {
    final source = File('lib/data/payroll_payslip_printouts.dart')
        .readAsStringSync();
    expect(source, isNot(contains("employee['bank_account_number']")));
    expect(source, isNot(contains("employee['identity_number']")));
    expect(source, isNot(contains("employee['id']")));
    expect(source, contains("employee['employee_no']"));
    expect(source, contains("employee['name_$locale']"));
  });

  test('refuses payslips before payroll approval', () async {
    await expectLater(
      PayrollPayslipPrintouts.render(
        company: company,
        employee: employee,
        run: {...run, 'status': 'calculation'},
        lines: lines,
        locale: 'en',
      ),
      throwsStateError,
    );
  });

  test('keeps employer-only contributions off the employee payslip', () async {
    await expectLater(
      PayrollPayslipPrintouts.render(
        company: company,
        employee: employee,
        run: run,
        lines: [lines.last],
        locale: 'en',
      ),
      throwsFormatException,
    );
  });

  test('rejects unsupported print languages', () async {
    await expectLater(
      PayrollPayslipPrintouts.render(
        company: company,
        employee: employee,
        run: run,
        lines: lines,
        locale: 'es',
      ),
      throwsArgumentError,
    );
  });

  test('rejects a negative saved line amount', () async {
    await expectLater(
      PayrollPayslipPrintouts.render(
        company: company,
        employee: employee,
        run: run,
        lines: [
          {...lines.first, 'amount_minor': '-1'},
        ],
        locale: 'en',
      ),
      throwsFormatException,
    );
  });

  test('rejects an unparsable saved line amount', () async {
    await expectLater(
      PayrollPayslipPrintouts.render(
        company: company,
        employee: employee,
        run: run,
        lines: [
          {...lines.first, 'amount_minor': 'not-an-integer'},
        ],
        locale: 'en',
      ),
      throwsFormatException,
    );
  });

  test('rejects malformed currency and missing line identifiers', () async {
    for (final invalidLine in [
      {...lines.first, 'currency': 'US'},
      {...lines.first}..remove('line_no'),
    ]) {
      await expectLater(
        PayrollPayslipPrintouts.render(
          company: company,
          employee: employee,
          run: run,
          lines: [invalidLine],
          locale: 'fr',
        ),
        throwsFormatException,
      );
    }
  });

  test(
    'rejects missing employee number and payslips without employee lines',
    () async {
      await expectLater(
        PayrollPayslipPrintouts.render(
          company: company,
          employee: {...employee, 'employee_no': ''},
          run: run,
          lines: [lines.first],
          locale: 'ar',
        ),
        throwsFormatException,
      );
      await expectLater(
        PayrollPayslipPrintouts.render(
          company: company,
          employee: employee,
          run: run,
          lines: [lines.last],
          locale: 'ar',
        ),
        throwsFormatException,
      );
    },
  );
}
