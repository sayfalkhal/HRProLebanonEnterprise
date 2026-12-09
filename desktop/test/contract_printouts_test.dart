import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/contract_printouts.dart';
import 'package:hrpro_desktop/data/host_client.dart';

void main() {
  const company = Company(
    'company-id',
    'LB01',
    {
      'ar': 'شركة اختبار لبنانية',
      'en': 'Lebanese Test Company',
      'fr': 'Société libanaise de test',
    },
    profile: {'address': 'Beirut synthetic office'},
  );
  const employee = EmployeeRecord(
    id: '10000000-0000-4000-a000-000000000001',
    employeeNo: 'EMP-000001',
    status: 'active',
    hireDate: '2020-03-04',
    version: 8,
    personal: {
      'name_ar': 'موظف اصطناعي',
      'name_en': 'Synthetic Employee',
      'name_fr': 'Employé synthétique',
      'bank_account_number': 'MUST_NOT_PRINT',
      'identity_number': 'MUST_NOT_PRINT_EITHER',
    },
  );
  const contract = {
    'id': 'synthetic-contract-id',
    'contract_type': 'fixed_term',
    'starts_on': '2025-01-01',
    'ends_on': '2025-12-31',
    'probation_ends_on': '2025-03-01',
    'status': 'signed',
    'version': 2,
    'details': {
      'position_title': 'Office Manager',
      'work_location': 'Beirut synthetic office',
      'salary_amount': '3500.00',
      'salary_currency': 'LBP',
      'pay_frequency': 'monthly',
      'allowances': [
        {'name': 'Transport', 'amount': '125.00'},
      ],
      'work_hours_per_week': 40,
      'annual_leave_days': 15,
      'work_schedule': 'Monday to Friday',
      'terms': 'Synthetic contract terms تتضمن شروطاً اصطناعية.',
      'additional_clauses': 'Synthetic additional clause.',
    },
  };

  test(
    'creates printable contract PDFs in Arabic, English and French',
    () async {
      for (final locale in ['ar', 'en', 'fr']) {
        final pdf = await ContractPrintouts.render(
          company: company,
          employee: employee,
          contract: contract,
          locale: locale,
        );
        expect(String.fromCharCodes(pdf.take(5)), '%PDF-', reason: locale);
        expect(pdf.length, greaterThan(1000), reason: locale);
      }
    },
  );

  test('rejects unsupported print languages', () async {
    await expectLater(
      ContractPrintouts.render(
        company: company,
        employee: employee,
        contract: contract,
        locale: 'es',
      ),
      throwsArgumentError,
    );
  });

  test(
    'preserves saved terms and does not claim that the printout is signed',
    () {
      final source = File(
        'lib/data/contract_printouts.dart',
      ).readAsStringSync();
      expect(source, contains("_paragraph(_string(details['terms']), locale)"));
      expect(
        source,
        contains("_paragraph(_string(details['additional_clauses']), locale)"),
      );
      expect(
        source,
        contains(
          'It contains no handwritten signature and does not certify that one was made.',
        ),
      );
      expect(
        source,
        contains('هذا الملف لا يتضمن توقيعاً يدوياً ولا يثبت حصوله.'),
      );
      expect(
        source,
        contains(
          'Elle ne contient aucune signature manuscrite et n’en certifie pas l’apposition.',
        ),
      );
      expect(source, isNot(contains("'bank_account_number'")));
      expect(source, isNot(contains("'identity_number'")));
    },
  );
}
