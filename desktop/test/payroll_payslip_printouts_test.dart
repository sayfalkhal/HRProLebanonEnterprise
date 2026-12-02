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
      'code': 'employer_nssf_contribution',
      'kind': 'employer_contribution',
      'currency': 'USD',
      'amount_minor': '12000',
    },
  ];

  test('renders payslips in Arabic, English and French', () async {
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
}
