import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/employee_printouts.dart';
import 'package:hrpro_desktop/data/host_client.dart';

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار لبنانية',
    'en': 'Lebanese Test Company',
    'fr': 'Société libanaise de test',
  });
  const employee = EmployeeRecord(
    id: '10000000-0000-4000-a000-000000000001',
    employeeNo: 'EMP-000001',
    status: 'active',
    hireDate: '2020-03-04',
    version: 8,
    personal: {
      'name_ar': 'موظف اصطناعي',
      'name_en': 'Synthetic Employee',
      'job_title': 'Operations Manager',
      'phone': '+961 70 000 000',
      'email': 'synthetic@example.test',
      'identity_number': 'SYNTHETIC-ID-01',
      'attendance_code': 'MUST-NOT-PRINT',
      'bank_account_number': 'MUST-NOT-PRINT-EITHER',
      'family_members': [
        {
          'name': 'Synthetic Relative',
          'relationship': 'sibling',
          'dependent': false,
        },
      ],
      'emergency_contacts': [
        {
          'name': 'Synthetic Contact',
          'relationship': 'friend',
          'phone': '+961 70 000 001',
        },
      ],
      'education': [
        {
          'institution': 'Synthetic University',
          'degree': 'BA',
          'field_of_study': 'Business',
          'graduation_year': '2015',
        },
      ],
      'work_experience': [
        {
          'employer': 'Synthetic Employer',
          'job_title': 'Coordinator',
          'start_date': '2016-01-01',
          'end_date': '2019-12-31',
          'description': 'Synthetic experience',
        },
      ],
    },
  );

  test('creates valid Arabic employee card and profile PDFs', () async {
    final card = await EmployeePrintouts.employeeCard(
      company: company,
      employee: employee,
      locale: 'ar',
    );
    final file = await EmployeePrintouts.employeeFile(
      company: company,
      employee: employee,
      locale: 'ar',
    );
    expect(String.fromCharCodes(card.take(5)), '%PDF-');
    expect(String.fromCharCodes(file.take(5)), '%PDF-');
    expect(card.length, greaterThan(1000));
    expect(file.length, greaterThan(card.length));

    final safePersonal = Map<String, dynamic>.from(employee.personal!)
      ..remove('attendance_code')
      ..remove('bank_account_number');
    final withoutExcludedFields = EmployeeRecord(
      id: employee.id,
      employeeNo: employee.employeeNo,
      status: employee.status,
      hireDate: employee.hireDate,
      version: employee.version,
      personal: safePersonal,
    );
    final comparableFile = await EmployeePrintouts.employeeFile(
      company: company,
      employee: withoutExcludedFields,
      locale: 'ar',
    );
    expect(file.length, comparableFile.length);

    final french = await EmployeePrintouts.employeeFile(
      company: company,
      employee: employee,
      locale: 'fr',
    );
    expect(String.fromCharCodes(french.take(5)), '%PDF-');
  });

  test(
    'emits a larger PDF when synthetic HR record sections are supplied',
    () async {
      final basic = await EmployeePrintouts.employeeFile(
        company: company,
        employee: employee,
        locale: 'en',
      );
      final complete = await EmployeePrintouts.employeeFile(
        company: company,
        employee: employee,
        locale: 'en',
        bundle: const EmployeePrintBundle(
          compensation: [
            {
              'effective_from': '2024-01-01',
              'revision': 2,
              'salary': {'base_lbp': 125000000, 'base_usd': 300},
            },
          ],
          promotions: [
            {
              'effective_from': '2023-02-01',
              'previous_title': 'Coordinator',
              'new_title': 'Manager',
              'reason': 'Synthetic promotion',
            },
          ],
          workSchedules: [
            {
              'effective_from': '2024-01-01',
              'name': 'Day shift',
              'weekdays': ['monday', 'tuesday'],
              'start_time': '08:00',
              'end_time': '16:00',
            },
          ],
          contracts: [
            {
              'contract_type': 'fixed_term',
              'starts_on': '2024-01-01',
              'status': 'signed',
              'details': {
                'position_title': 'Manager',
                'terms': 'Synthetic terms',
              },
            },
          ],
          documents: [
            {
              'expires_on': '2028-01-01',
              'metadata': {
                'file_name': 'synthetic-contract.pdf',
                'content_type': 'application/pdf',
                'content_base64': 'MUST-NOT-BE-PRINTED',
              },
            },
          ],
          leaves: [
            {
              'leave_type': 'annual',
              'starts_on': '2024-07-01',
              'ends_on': '2024-07-05',
              'status': 'approved',
            },
          ],
          loans: [
            {
              'loan_type': 'advance',
              'currency': 'LBP',
              'status': 'paid',
              'details': {
                'principal': '1000000.00',
                'balance': '0.00',
                'installments': [
                  {
                    'due_on': '2024-02-01',
                    'amount': '500000.00',
                    'remaining': '0.00',
                  },
                ],
              },
            },
          ],
          assets: [
            {
              'asset_type': 'laptop',
              'assigned_on': '2024-01-01',
              'status': 'active',
              'details': {'name': 'Synthetic laptop', 'asset_tag': 'ASSET-01'},
            },
          ],
          performance: [
            {
              'review_period': 'annual',
              'period_start': '2023-01-01',
              'period_end': '2023-12-31',
              'overall_rating': 4,
              'details': {'summary': 'Synthetic review'},
            },
          ],
          training: [
            {
              'training_type': 'internal',
              'status': 'completed',
              'starts_on': '2024-04-01',
              'ends_on': '2024-04-01',
              'duration_hours': 4,
              'details': {'course_name': 'Synthetic safety training'},
            },
          ],
          // EmployeePrintBundle.history below is general employee history;
          // the disciplinary event history route is not part of this bundle.
          disciplinary: [
            {
              'record_type': 'conduct',
              'status': 'closed',
              'recorded_on': '2024-05-01',
              'details': {'summary': 'Synthetic record'},
            },
          ],
          history: [
            {
              'occurred_at': '2024-05-01T12:00:00Z',
              'action': 'updated',
              'version': 3,
              'changed_fields': ['job_title'],
            },
          ],
        ),
      );
      expect(String.fromCharCodes(complete.take(5)), '%PDF-');
      expect(complete.length, greaterThan(basic.length + 1000));

      // `employeeFile` returns serialized bytes only. This test has no PDF
      // text-extraction dependency, so the signature/length checks above do
      // not prove which disciplinary fields are visible in the rendered PDF.
      // Raw byte substring assertions would not reliably inspect PDF text.
      // The production section also excludes `closure_note` from its field
      // list; that contract needs a parser or renderer test seam for a
      // field-level assertion.

      const documentWithoutContent = EmployeePrintBundle(
        documents: [
          {
            'metadata': {'file_name': 'synthetic-document.pdf'},
          },
        ],
      );
      const documentWithContent = EmployeePrintBundle(
        documents: [
          {
            'metadata': {
              'file_name': 'synthetic-document.pdf',
              'content_base64': 'MUST-NOT-BE-PRINTED',
            },
          },
        ],
      );
      final safeDocumentPdf = await EmployeePrintouts.employeeFile(
        company: company,
        employee: employee,
        locale: 'en',
        bundle: documentWithoutContent,
      );
      final documentPdf = await EmployeePrintouts.employeeFile(
        company: company,
        employee: employee,
        locale: 'en',
        bundle: documentWithContent,
      );
      expect(documentPdf.length, safeDocumentPdf.length);
    },
  );
}
