import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/windows_file_dialog.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_directory.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends SessionController {
  @override
  String? build() => 'employee-test-session';
}

class _PrintFileRecorder implements EmployeePrintFiles {
  var saveCalls = 0;

  @override
  Future<bool> saveAndOpen(String suggestedName, List<int> bytes) async {
    saveCalls++;
    return true;
  }
}

http.Response _json(Object value, int code) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _correctionBranchId = '10000000-0000-4000-a000-000000000081';
const _correctionUnitId = '20000000-0000-4000-a000-000000000082';

Map<String, dynamic> _correctionCandidate({
  required String id,
  required String employeeNo,
  required int version,
  String? branchId = _correctionBranchId,
}) => {
  'employee_id': id,
  'employee_no': employeeNo,
  'employee_version': version,
  'branch_id': branchId,
  'organization_unit_id': _correctionUnitId,
  'organization_unit_code': 'HR',
  'organization_unit_name_ar': 'الموارد البشرية',
  'organization_unit_name_en': 'People Operations',
  'organization_unit_name_fr': 'Ressources humaines',
};

Map<String, dynamic> _employeeDirectoryResponse({
  required bool canCorrect,
}) => {
  'employees': <Map<String, dynamic>>[],
  'branches': [
    {
      'id': _correctionBranchId,
      'code': 'NORTH',
      'name_ar': 'فرع الشمال',
      'name_en': 'North branch',
      'name_fr': 'Succursale Nord',
      'version': 1,
      'archived': false,
      'can_manage_employees': false,
      'can_read_sensitive': false,
      'can_create_employee': false,
    },
  ],
  'organization_units': <Map<String, dynamic>>[],
  'can_manage': false,
  'can_read_sensitive': false,
  'can_correct_organization_link': canCorrect,
};

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة الاختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  Widget app(
    HostClient client,
    Locale locale, {
    EmployeePrintFiles? printFiles,
  }) => ProviderScope(
    overrides: [
      sessionProvider.overrideWith(_SignedIn.new),
      hostProvider.overrideWithValue(client),
      if (printFiles != null)
        employeePrintFilesProvider.overrideWithValue(printFiles),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: const EmployeeDirectoryPage(company: company),
    ),
  );

  Future<void> open(
    WidgetTester tester,
    MockClient client, {
    Locale locale = const Locale('en'),
    Size size = const Size(1024, 768),
    EmployeePrintFiles? printFiles,
  }) async {
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      app(
        HostClient(
          Uri.parse('https://server200:8788'),
          client,
          allowLoopbackHttp: false,
        ),
        locale,
        printFiles: printFiles,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('manager creates a private employee with an automatic number', (
    tester,
  ) async {
    final rows = <Map<String, dynamic>>[];
    Map<String, dynamic>? saved;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer employee-test-session');
      if (request.method == 'GET') {
        if (request.url.path.endsWith('/history')) {
          return _json({
            'history': [
              {
                'id': 1,
                'employee_id': 'employee-1',
                'action': 'transferred',
                'version': 3,
                'changed_fields': ['branch_id'],
                'occurred_at': '2026-11-30T10:00:00Z',
              },
            ],
          }, 200);
        }
        return _json({
          'employees': rows,
          'branches': [
            {
              'id': '10000000-0000-4000-a000-000000000001',
              'code': 'NORTH',
              'name_ar': 'فرع الشمال',
              'name_en': 'North branch',
              'name_fr': 'Succursale Nord',
              'version': 1,
              'archived': false,
            'can_manage_employees': true,
            'can_read_sensitive': true,
            'can_create_employee': true,
              'can_manage_employees': true,
              'can_read_sensitive': true,
              'can_create_employee': true,
            },
          ],
          'organization_units': [
            {
              'id': '20000000-0000-4000-a000-000000000002',
              'kind': 'department',
              'code': 'HR',
              'name_ar': 'الموارد البشرية',
              'name_en': 'People',
              'name_fr': 'Personnel',
              'version': 1,
              'depth': 0,
              'parent_id': null,
              'parent_code': null,
              'branch_id': '10000000-0000-4000-a000-000000000001',
              'branch_code': 'NORTH',
              'archived': false,
            },
          ],
          'can_manage': true,
          'can_read_sensitive': true,
        }, 200);
      }
      saved = jsonDecode(request.body) as Map<String, dynamic>;
      expect(
        request.headers['x-operation-id'],
        matches(RegExp(r'^[0-9a-f-]{36}$')),
      );
      if (request.method == 'PUT') {
        expect(request.headers['if-match'], '1');
        final record = <String, dynamic>{
          ...rows.single,
          'employee_no': saved!['employee_no'],
          'hire_date': saved!['hire_date'],
          'branch_id': saved!['branch_id'],
          'organization_unit_id': saved!['organization_unit_id'],
          'version': 2,
          'personal': saved!['personal'],
        };
        rows[0] = record;
        return _json({'employee': record}, 200);
      }
      if (request.method == 'PATCH') {
        expect(request.headers['if-match'], '2');
        final record = <String, dynamic>{
          ...rows.single,
          'branch_id': saved!['branch_id'],
          'organization_unit_id': saved!['organization_unit_id'],
          'version': 3,
        };
        rows[0] = record;
        return _json({'employee': record}, 200);
      }
      expect(request.method, 'POST');
      final record = <String, dynamic>{
        'id': 'employee-1',
        'company_id': company.id,
        'employee_no': 'EMP-000001',
        'status': 'active',
        'hire_date': saved!['hire_date'],
        'branch_id': null,
        'organization_unit_id': null,
        'version': 1,
        'personal': saved!['personal'],
        'can_manage': true,
        'can_read_sensitive': true,
      };
      rows.add(record);
      return _json({'employee': record}, 201);
    });

    await open(tester, client);
    expect(find.text('No employees have been added yet.'), findsOneWidget);
    await tester.tap(find.text('Add employee'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-branch')));
    await tester.pumpAndSettle();
    expect(find.text('No branch'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('employee-name-ar')),
      'موظف تجريبي',
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-name-en')),
      'Synthetic Employee',
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-national-id')),
      'LB-ID-SYNTH-001',
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-passport-number')),
      'p-synth-0001',
    );
    await tester.tap(find.byKey(const ValueKey('employee-branch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North branch · NORTH').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-organization-unit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('People · HR').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-add-family-member')),
    );
    await tester.tap(find.byKey(const ValueKey('employee-add-family-member')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('employee-family-name-0')),
      'Synthetic Family Member',
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-family-relationship-0')),
      'Child',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-add-emergency-contact')),
    );
    await tester.tap(
      find.byKey(const ValueKey('employee-add-emergency-contact')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('employee-emergency-name-0')),
      'Synthetic Emergency Contact',
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-emergency-relationship-0')),
      'Sibling',
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-emergency-phone-0')),
      '+961 70 000002',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-add-education')),
    );
    await tester.tap(find.byKey(const ValueKey('employee-add-education')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('employee-education-institution-0')),
      'Synthetic Beirut University',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-education-degree-0')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-education-degree-0')),
      'Synthetic BS',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-education-field-0')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-education-field-0')),
      'Synthetic Systems',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-education-year-0')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-education-year-0')),
      '2015',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-add-work-experience')),
    );
    await tester.tap(
      find.byKey(const ValueKey('employee-add-work-experience')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-work-employer-0')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-work-employer-0')),
      'Synthetic Previous Employer',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-work-title-0')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-work-title-0')),
      'Synthetic Analyst',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-work-start-date-0')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-work-start-date-0')),
      '2016-02-01',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-work-end-date-0')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-work-end-date-0')),
      '2019-11-30',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-attendance-code')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-attendance-code')),
      'SYNTH-BADGE-001',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-attendance-method')),
    );
    await tester.tap(find.byKey(const ValueKey('employee-attendance-method')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Attendance device').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-job-title')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-job-title')),
      'Synthetic Operations Coordinator',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-employment-type')),
    );
    await tester.tap(find.byKey(const ValueKey('employee-employment-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full-time').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-work-location')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-work-location')),
      'Synthetic North Office',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-probation-end-date')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-probation-end-date')),
      '2020-06-04',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-bank-name')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-bank-name')),
      'Synthetic Cedar Bank',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-bank-branch')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-bank-branch')),
      'Synthetic North Branch',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-bank-account-number')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-bank-account-number')),
      'SYNTH-ACCOUNT-001',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-bank-iban')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-bank-iban')),
      'lb00synth00000000000000000001',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-bank-swift')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-bank-swift')),
      'synthlbx',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-nssf-number')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-nssf-number')),
      'SYNTH-NSSF-001',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-nssf-registration-date')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-nssf-registration-date')),
      '2000-04-05',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-nssf-stopped-date')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-nssf-stopped-date')),
      '2010-01-31',
    );
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data != null &&
            [
              'NSSF status: Stopped',
              'حالة الضمان: موقوف',
              'Statut CNSS : Arrêté',
            ].any(widget.data!.contains),
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-tax-identifier')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-tax-identifier')),
      'SYNTH-TAX-001',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-tax-exemption-reference')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-tax-exemption-reference')),
      'SYNTH-EXEMPT-001',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('employee-phone')));
    await tester.enterText(
      find.byKey(const ValueKey('employee-phone')),
      '+961 70 000000',
    );
    await tester.tap(find.text('Save employee'));
    await tester.pumpAndSettle();

    expect(saved?['employee_no'], isNull);
    expect(saved?['personal']['name_ar'], 'موظف تجريبي');
    expect(saved?['personal']['phone'], '+961 70 000000');
    expect(saved?['personal']['identity_number'], 'LB-ID-SYNTH-001');
    expect(saved?['personal']['passport_number'], 'P-SYNTH-0001');
    expect(saved?['personal']['job_title'], 'Synthetic Operations Coordinator');
    expect(saved?['personal']['employment_type'], 'full_time');
    expect(saved?['personal']['work_location'], 'Synthetic North Office');
    expect(saved?['personal']['probation_end_date'], '2020-06-04');
    expect(saved?['personal']['attendance_code'], 'SYNTH-BADGE-001');
    expect(saved?['personal']['attendance_method'], 'device');
    expect(saved?['personal']['bank_name'], 'Synthetic Cedar Bank');
    expect(saved?['personal']['bank_branch'], 'Synthetic North Branch');
    expect(saved?['personal']['bank_account_number'], 'SYNTH-ACCOUNT-001');
    expect(saved?['personal']['bank_iban'], 'LB00SYNTH00000000000000000001');
    expect(saved?['personal']['bank_swift_code'], 'SYNTHLBX');
    expect(saved?['personal']['nssf_number'], 'SYNTH-NSSF-001');
    expect(saved?['personal']['nssf_registration_date'], '2000-04-05');
    expect(saved?['personal']['nssf_stopped_date'], '2010-01-31');
    expect(saved?['personal']['tax_identifier'], 'SYNTH-TAX-001');
    expect(saved?['personal']['tax_exemption_reference'], 'SYNTH-EXEMPT-001');
    expect(saved?['personal']['education'], [
      {
        'institution': 'Synthetic Beirut University',
        'degree': 'Synthetic BS',
        'field_of_study': 'Synthetic Systems',
        'graduation_year': '2015',
      },
    ]);
    expect(saved?['personal']['work_experience'], [
      {
        'employer': 'Synthetic Previous Employer',
        'job_title': 'Synthetic Analyst',
        'start_date': '2016-02-01',
        'end_date': '2019-11-30',
        'description': '',
      },
    ]);
    expect(saved?['personal']['family_members'], [
      {
        'name': 'Synthetic Family Member',
        'relationship': 'Child',
        'dependent': false,
      },
    ]);
    expect(saved?['personal']['emergency_contacts'], [
      {
        'name': 'Synthetic Emergency Contact',
        'relationship': 'Sibling',
        'phone': '+961 70 000002',
      },
    ]);
    expect(saved?['branch_id'], '10000000-0000-4000-a000-000000000001');
    expect(
      saved?['organization_unit_id'],
      '20000000-0000-4000-a000-000000000002',
    );
    expect(saved?['hire_date'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(find.text('Synthetic Employee'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit profile'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('employee-name-en')),
      'Updated Synthetic Employee',
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(saved?['personal']['name_en'], 'Updated Synthetic Employee');
    expect(find.text('Updated Synthetic Employee'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transfer employee'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-transfer-branch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North branch · NORTH').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-transfer-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('North branch · NORTH'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('transferred · v3'), findsOneWidget);
    expect(find.textContaining('branch_id'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch-only create exposes only create-capable branches', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method != 'GET') {
        fail('The branch create options test must not submit an employee.');
      }
      if (request.url.path.endsWith('/job-titles')) {
        return _json({'job_titles': <Map<String, dynamic>>[], 'can_manage': false}, 200);
      }
      if (request.url.path.endsWith('/grades')) {
        return _json({'grades': <Map<String, dynamic>>[], 'can_manage': false}, 200);
      }
      if (request.url.path.endsWith('/employment-types')) {
        return _json({'employment_types': <Map<String, dynamic>>[], 'can_manage': false}, 200);
      }
      return _json({
        'employees': <Map<String, dynamic>>[],
        'branches': [
          {
            'id': 'branch-create-a',
            'code': 'A01',
            'name_ar': 'فرع ألف',
            'name_en': 'Branch Alpha',
            'name_fr': 'Succursale Alpha',
            'version': 1,
            'archived': false,
            'can_manage_employees': true,
            'can_read_sensitive': true,
            'can_create_employee': true,
          },
          {
            'id': 'branch-create-b',
            'code': 'B02',
            'name_ar': 'فرع باء',
            'name_en': 'Branch Beta',
            'name_fr': 'Succursale Beta',
            'version': 1,
            'archived': false,
            'can_manage_employees': false,
            'can_read_sensitive': false,
            'can_create_employee': false,
          },
          {
            'id': 'branch-create-old',
            'code': 'OLD',
            'name_ar': 'فرع مؤرشف',
            'name_en': 'Archived Branch',
            'name_fr': 'Succursale archivée',
            'version': 1,
            'archived': true,
            'can_manage_employees': true,
            'can_read_sensitive': true,
            'can_create_employee': true,
          },
        ],
        'organization_units': <Map<String, dynamic>>[],
        'can_manage': false,
        'can_read_sensitive': false,
      }, 200);
    });
    await open(tester, client);

    expect(find.text('Add employee'), findsOneWidget);
    await tester.tap(find.text('Add employee'));
    await tester.pumpAndSettle();
    final branchField = find.byKey(const ValueKey('employee-branch'));
    expect(branchField, findsOneWidget);
    await tester.tap(branchField);
    await tester.pumpAndSettle();
    expect(find.text('Branch Alpha · A01'), findsOneWidget);
    expect(find.text('Branch Beta · B02'), findsNothing);
    expect(find.text('Archived Branch · OLD'), findsNothing);
    expect(find.text('No branch'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('row capabilities gate edit and sensitive actions per employee', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method != 'GET') {
        fail('The capability test must not submit changes.');
      }
      return _json({
        'employees': [
          {
            'id': 'employee-branch-reader',
            'employee_no': 'EMP-000101',
            'status': 'active',
            'hire_date': '2020-01-01',
            'branch_id': 'branch-reader',
            'organization_unit_id': null,
            'version': 1,
            'personal': null,
            'can_manage': false,
            'can_read_sensitive': false,
          },
          {
            'id': 'employee-branch-manager',
            'employee_no': 'EMP-000102',
            'status': 'active',
            'hire_date': '2021-01-01',
            'branch_id': 'branch-manager',
            'organization_unit_id': null,
            'version': 2,
            'personal': {'name_en': 'Sensitive Branch Employee'},
            'can_manage': true,
            'can_read_sensitive': true,
          },
        ],
        'branches': [
          {
            'id': 'branch-reader',
            'code': 'READ',
            'name_ar': 'فرع القراءة',
            'name_en': 'Reader Branch',
            'name_fr': 'Succursale lecteur',
            'version': 1,
            'archived': false,
            'can_manage_employees': false,
            'can_read_sensitive': false,
            'can_create_employee': false,
          },
          {
            'id': 'branch-manager',
            'code': 'MGR',
            'name_ar': 'فرع الإدارة',
            'name_en': 'Manager Branch',
            'name_fr': 'Succursale gestionnaire',
            'version': 1,
            'archived': false,
            'can_manage_employees': true,
            'can_read_sensitive': true,
            'can_create_employee': true,
          },
        ],
        'organization_units': <Map<String, dynamic>>[],
        'can_manage': false,
        'can_read_sensitive': false,
      }, 200);
    });
    await open(tester, client);

    expect(find.text('EMP-000101'), findsOneWidget);
    expect(find.text('Sensitive Branch Employee'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>).at(0));
    await tester.pumpAndSettle();
    expect(find.text('Edit profile'), findsNothing);
    expect(find.text('History'), findsNothing);
    expect(find.text('Transfer employee'), findsNothing);
    expect(find.text('Print employee file'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    expect(find.text('Edit profile'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Transfer employee'), findsOneWidget);
    expect(find.text('Compensation'), findsOneWidget);
    expect(find.text('Print employee file'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('manager assigns one schedule to the selected employee group', (
    tester,
  ) async {
    const employeeOne = '10000000-0000-4000-a000-000000000011';
    const employeeTwo = '10000000-0000-4000-a000-000000000012';
    final employees = [
      {
        'id': employeeOne,
        'employee_no': 'EMP-000011',
        'status': 'active',
        'hire_date': '2020-01-01',
        'version': 2,
        'personal': {'name_en': 'Synthetic One'},
        'can_manage': true,
        'can_read_sensitive': true,
      },
      {
        'id': employeeTwo,
        'employee_no': 'EMP-000012',
        'status': 'active',
        'hire_date': '2021-01-01',
        'version': 4,
        'personal': {'name_en': 'Synthetic Two'},
        'can_manage': true,
        'can_read_sensitive': true,
      },
    ];
    Map<String, dynamic>? submitted;
    var assignmentCount = 0;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer employee-test-session');
      if (request.method == 'GET') {
        return _json({
          'employees': employees,
          'branches': <Map<String, dynamic>>[],
          'organization_units': <Map<String, dynamic>>[],
          'can_manage': true,
          'can_read_sensitive': true,
        }, 200);
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/work-schedules/assignments',
      );
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      assignmentCount++;
      return _json({
        'assignment': {
          'assigned_count': 2,
          'changes': [
            {'employee_id': employeeOne},
            {'employee_id': employeeTwo},
          ],
        },
      }, 201);
    });
    await open(tester, client, size: const Size(1080, 980));

    await tester.tap(
      find.byKey(const ValueKey('employee-select-$employeeOne')),
    );
    await tester.tap(
      find.byKey(const ValueKey('employee-select-$employeeTwo')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assign group schedule'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 active employees'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('work-schedule-name')),
      'Synthetic team day shift',
    );
    await tester.tap(find.text('Review change'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm schedule change'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(assignmentCount, 1);
    expect(submitted?['employee_ids'], [employeeOne, employeeTwo]);
    expect(submitted?['name'], 'Synthetic team day shift');
    expect(tester.takeException(), isNull);
  });

  testWidgets('manager reviews and swaps two recurring schedules', (
    tester,
  ) async {
    const employeeOne = '10000000-0000-4000-a000-000000000021';
    const employeeTwo = '10000000-0000-4000-a000-000000000022';
    final employees = [
      {
        'id': employeeOne,
        'employee_no': 'EMP-000021',
        'status': 'active',
        'hire_date': '2020-01-01',
        'version': 2,
        'personal': {'name_en': 'Synthetic One'},
        'can_manage': true,
        'can_read_sensitive': true,
      },
      {
        'id': employeeTwo,
        'employee_no': 'EMP-000022',
        'status': 'active',
        'hire_date': '2021-01-01',
        'version': 4,
        'personal': {'name_en': 'Synthetic Two'},
        'can_manage': true,
        'can_read_sensitive': true,
      },
    ];
    Map<String, dynamic>? submitted;
    var swapCount = 0;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer employee-test-session');
      if (request.method == 'GET') {
        return _json({
          'employees': employees,
          'branches': <Map<String, dynamic>>[],
          'organization_units': <Map<String, dynamic>>[],
          'can_manage': true,
          'can_read_sensitive': true,
        }, 200);
      }
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/companies/company-id/work-schedules/swaps');
      expect(request.headers['x-operation-id'], isNotEmpty);
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      swapCount++;
      return _json({
        'swap': {'swapped_count': 2, 'changes': []},
      }, 201);
    });
    await open(tester, client, size: const Size(1080, 980));

    await tester.tap(
      find.byKey(const ValueKey('employee-select-$employeeOne')),
    );
    await tester.tap(
      find.byKey(const ValueKey('employee-select-$employeeTwo')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('swap-work-schedules')));
    await tester.pumpAndSettle();

    expect(find.text('Swap recurring schedules'), findsOneWidget);
    expect(find.text('Synthetic One'), findsNWidgets(2));
    expect(find.text('Synthetic Two'), findsNWidgets(2));
    expect(find.textContaining('Will receive'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('confirm-work-schedule-swap')));
    await tester.pumpAndSettle();

    expect(swapCount, 1);
    expect(submitted?['employee_ids'], [employeeOne, employeeTwo]);
    expect(
      submitted?['effective_from'],
      matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'redacts personal information and hides creation without access',
    (tester) async {
      final client = MockClient(
        (_) async => _json({
          'employees': [
            {
              'id': 'employee-2',
              'company_id': company.id,
              'employee_no': 'EMP-000009',
              'status': 'active',
              'hire_date': '2022-01-03',
              'branch_id': null,
              'organization_unit_id': null,
              'version': 1,
              'personal': null,
              'can_manage': true,
              'can_read_sensitive': false,
            },
          ],
          'can_manage': true,
          'can_read_sensitive': false,
        }, 200),
      );
      await open(
        tester,
        client,
        locale: const Locale('ar'),
        size: const Size(512, 384),
      );
      expect(find.text('EMP-000009'), findsOneWidget);
      expect(find.text('إضافة موظف'), findsNothing);
      expect(
        Directionality.of(tester.element(find.text('دليل الموظفين'))),
        TextDirection.rtl,
      );
      await tester.tap(find.text('EMP-000009'));
      await tester.pumpAndSettle();
      expect(find.text('المعلومات الشخصية'), findsOneWidget);
      expect(
        find.text('تحتاج هذه البيانات إلى صلاحية قراءة البيانات الحساسة.'),
        findsOneWidget,
      );
      expect(find.text('رمز بطاقة الحضور'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('opens employee tabs and loads protected history on demand', (
    tester,
  ) async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path.endsWith('/compensation')) {
        return _json({'history': []}, 200);
      }
      if (request.url.path.endsWith('/documents')) {
        return _json({
          'documents': [
            {
              'id': 'synthetic-document-1',
              'expires_on': '2028-01-01',
              'metadata': {
                'file_name': 'synthetic-contract.pdf',
                'content_type': 'application/pdf',
              },
            },
          ],
        }, 200);
      }
      return _json({
        'employees': [
          {
            'id': 'employee-profile-1',
            'company_id': company.id,
            'employee_no': 'EMP-000001',
            'status': 'active',
            'hire_date': '2021-01-10',
            'branch_id': null,
            'organization_unit_id': null,
            'version': 1,
            'personal': {
              'name_ar': 'موظف اصطناعي',
              'name_en': 'Synthetic Employee',
              'phone': '+961 70 000 000',
              'email': 'synthetic@example.test',
              'identity_number': 'SYN-ID-001',
            },
            'can_manage': false,
            'can_read_sensitive': true,
          },
        ],
        'branches': [],
        'organization_units': [],
        'can_manage': false,
        'can_read_sensitive': true,
      }, 200);
    });
    await open(tester, client);
    await tester.tap(find.textContaining('EMP-000001'));
    await tester.pumpAndSettle();
    expect(find.text('Personal Information'), findsOneWidget);
    expect(find.text('SYN-ID-001'), findsOneWidget);
    expect(find.text('Contracts'), findsOneWidget);
    expect(find.text('Documents'), findsOneWidget);
    expect(find.text('Emergency Contacts'), findsOneWidget);
    expect(find.text('Employee History'), findsOneWidget);
    expect(paths.any((path) => path.endsWith('/compensation')), isFalse);

    final contactTab = find.text('Contact Information');
    await tester.ensureVisible(contactTab);
    await tester.tap(contactTab);
    await tester.pumpAndSettle();
    expect(find.text('synthetic@example.test'), findsOneWidget);

    final salaryTab = find.text('Salary Information');
    await tester.ensureVisible(salaryTab);
    await tester.tap(salaryTab);
    await tester.pumpAndSettle();
    expect(paths.where((path) => path.endsWith('/compensation')), hasLength(1));
    expect(find.text('No records.'), findsOneWidget);

    final documentsTab = find.text('Documents');
    await tester.ensureVisible(documentsTab);
    await tester.tap(documentsTab);
    await tester.pumpAndSettle();
    expect(paths.where((path) => path.endsWith('/documents')), hasLength(1));
    expect(find.text('synthetic-contract.pdf'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('correction panel requires the dedicated capability', (
    tester,
  ) async {
    var correctionListRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/organization-link-corrections')) {
        correctionListRequests++;
        return _json({'corrections': [], 'next_cursor': null}, 200);
      }
      expect(request.url.path, '/v1/companies/company-id/employees');
      return _json(_employeeDirectoryResponse(canCorrect: false), 200);
    });
    await open(tester, client);

    expect(
      find.byKey(const ValueKey('employee-organization-link-corrections')),
      findsNothing,
    );
    expect(correctionListRequests, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capability panel shows only minimal eligible candidate data', (
    tester,
  ) async {
    var correctionListRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/organization-link-corrections')) {
        correctionListRequests++;
        expect(request.url.queryParameters['limit'], '50');
        expect(request.url.queryParameters['cursor'], isNull);
        return _json({
          'corrections': [
            {
              ..._correctionCandidate(
                id: '30000000-0000-4000-a000-000000000083',
                employeeNo: 'SAFE-ARCH-0001',
                version: 9,
              ),
              'personal': {'name_en': 'RAW_PRIVATE_EMPLOYEE_MARKER'},
            },
          ],
          'next_cursor': null,
        }, 200);
      }
      return _json(_employeeDirectoryResponse(canCorrect: true), 200);
    });
    await open(tester, client);

    expect(
      find.byKey(const ValueKey('employee-organization-link-corrections')),
      findsOneWidget,
    );
    expect(find.textContaining('SAFE-ARCH-0001'), findsOneWidget);
    expect(find.textContaining('North branch · NORTH'), findsOneWidget);
    expect(find.textContaining('People Operations · HR'), findsOneWidget);
    expect(find.text('RAW_PRIVATE_EMPLOYEE_MARKER'), findsNothing);
    expect(correctionListRequests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('company-level candidate shows localized no-branch label', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/organization-link-corrections')) {
        return _json({
          'corrections': [
            _correctionCandidate(
              id: '30000000-0000-4000-a000-000000000088',
              employeeNo: 'SAFE-COMPANY-0001',
              version: 3,
              branchId: null,
            ),
          ],
          'next_cursor': null,
        }, 200);
      }
      return _json(_employeeDirectoryResponse(canCorrect: true), 200);
    });
    await open(tester, client);

    expect(find.text('Company-level · no branch'), findsOneWidget);
    await tester.tap(find.text('Correct link'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Company-level · no branch'),
      ),
      findsOneWidget,
    );
    expect(find.text('SAFE-COMPANY-0001'), findsWidgets);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('correction list pages and refresh restarts at the first page', (
    tester,
  ) async {
    final cursors = <String?>[];
    var pageOneCalls = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/organization-link-corrections')) {
        final cursor = request.url.queryParameters['cursor'];
        cursors.add(cursor);
        if (cursor == 'opaque-page-two') {
          return _json({
            'corrections': [
              _correctionCandidate(
                id: '30000000-0000-4000-a000-000000000085',
                employeeNo: 'SAFE-ARCH-0002',
                version: 5,
              ),
            ],
            'next_cursor': null,
          }, 200);
        }
        pageOneCalls++;
        return _json({
          'corrections': [
            _correctionCandidate(
              id: '30000000-0000-4000-a000-000000000084',
              employeeNo: 'SAFE-ARCH-0001',
              version: 4,
            ),
          ],
          'next_cursor': pageOneCalls == 1 ? 'opaque-page-two' : null,
        }, 200);
      }
      return _json(_employeeDirectoryResponse(canCorrect: true), 200);
    });
    await open(tester, client);

    expect(find.textContaining('SAFE-ARCH-0001'), findsOneWidget);
    await tester.ensureVisible(find.text('Load more'));
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.textContaining('SAFE-ARCH-0002'), findsOneWidget);

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(cursors, [null, 'opaque-page-two', null]);
    expect(find.textContaining('SAFE-ARCH-0001'), findsOneWidget);
    expect(find.textContaining('SAFE-ARCH-0002'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reason validates UTF-8 bytes and submits versioned request', (
    tester,
  ) async {
    Map<String, dynamic>? submitted;
    Map<String, String>? submitHeaders;
    var corrected = false;
    var pageOneCalls = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/organization-link-corrections')) {
        pageOneCalls++;
        return _json({
          'corrections': corrected
              ? <Map<String, dynamic>>[]
              : [
                  _correctionCandidate(
                    id: '30000000-0000-4000-a000-000000000086',
                    employeeNo: 'SAFE-ARCH-0003',
                    version: 12,
                  ),
                ],
          'next_cursor': null,
        }, 200);
      }
      if (request.method == 'POST') {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/' +
              '30000000-0000-4000-a000-000000000086/organization-link-correction',
        );
        submitted = jsonDecode(request.body) as Map<String, dynamic>;
        submitHeaders = request.headers;
        corrected = true;
        return _json({'message': 'corrected'}, 200);
      }
      return _json(_employeeDirectoryResponse(canCorrect: true), 200);
    });
    await open(tester, client);

    await tester.tap(find.text('Correct link'));
    await tester.pumpAndSettle();
    final reasonField = find.byType(TextField).last;
    final confirm = find.widgetWithText(FilledButton, 'Confirm correction');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(reasonField, 'é' * 251);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    final validReason = 'é' * 250;
    await tester.enterText(reasonField, validReason);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(submitted, {'reason': validReason});
    expect(submitHeaders?['if-match'], '12');
    expect(
      submitHeaders?['x-operation-id'],
      matches(RegExp(r'^[0-9a-f-]{36}$')),
    );
    expect(pageOneCalls, 2);
    expect(find.textContaining('SAFE-ARCH-0003'), findsNothing);
    expect(
      find.text(
        'The organization unit link was corrected and the list refreshed.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('conflict and denial show generic correction feedback', (
    tester,
  ) async {
    var submissions = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/organization-link-corrections')) {
        return _json({
          'corrections': [
            _correctionCandidate(
              id: '30000000-0000-4000-a000-000000000087',
              employeeNo: 'SAFE-ARCH-0004',
              version: 6,
            ),
          ],
          'next_cursor': null,
        }, 200);
      }
      if (request.method == 'POST') {
        submissions++;
        return _json({
          'error': submissions == 1 ? 'conflict' : 'forbidden',
          'private_marker': 'RAW_PRIVATE_EMPLOYEE_MARKER',
        }, submissions == 1 ? 409 : 403);
      }
      return _json(_employeeDirectoryResponse(canCorrect: true), 200);
    });
    await open(tester, client);

    Future<void> submitReason() async {
      await tester.tap(find.text('Correct link'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'Verified correction reason',
      );
      await tester.tap(find.text('Confirm correction'));
      await tester.pumpAndSettle();
    }

    await submitReason();
    expect(
      find.text(
        'The employee changed or is no longer eligible. Refresh the list and try again.',
      ),
      findsOneWidget,
    );
    expect(find.text('RAW_PRIVATE_EMPLOYEE_MARKER'), findsNothing);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await submitReason();
    expect(
      find.text('You do not have permission for this action.'),
      findsOneWidget,
    );
    expect(find.text('RAW_PRIVATE_EMPLOYEE_MARKER'), findsNothing);
    expect(submissions, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disciplinary load failure aborts employee PDF save and open', (
    tester,
  ) async {
    const employeeId = 'synthetic-print-employee';
    const employeeNo = 'SYN-PRINT-001';
    var disciplinaryReads = 0;
    final files = _PrintFileRecorder();
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer employee-test-session');
      final path = request.url.path;
      if (path == '/v1/companies/company-id/employees') {
        return _json({
          'employees': [
            {
              'id': employeeId,
              'company_id': company.id,
              'employee_no': employeeNo,
              'status': 'active',
              'hire_date': '2021-01-10',
              'branch_id': null,
              'organization_unit_id': null,
              'version': 1,
              'personal': {'name_en': 'Synthetic Print Employee'},
              'can_manage': false,
              'can_read_sensitive': true,
            },
          ],
          'branches': <Map<String, dynamic>>[],
          'organization_units': <Map<String, dynamic>>[],
          'can_manage': false,
          'can_read_sensitive': true,
        }, 200);
      }
      if (path.endsWith('/disciplinary')) {
        disciplinaryReads++;
        return _json({'error': 'synthetic_forbidden'}, 403);
      }
      if (path.endsWith('/compensation')) return _json({'history': []}, 200);
      if (path.endsWith('/promotions')) return _json({'promotions': []}, 200);
      if (path.endsWith('/work-schedules')) return _json({'changes': []}, 200);
      if (path.endsWith('/contracts')) return _json({'contracts': []}, 200);
      if (path.endsWith('/documents')) return _json({'documents': []}, 200);
      if (path.endsWith('/leaves')) return _json({'leaves': []}, 200);
      if (path.endsWith('/loans')) return _json({'loans': []}, 200);
      if (path.endsWith('/assets')) return _json({'assets': []}, 200);
      if (path.endsWith('/performance')) return _json({'reviews': []}, 200);
      if (path.endsWith('/training')) return _json({'training': []}, 200);
      if (path.endsWith('/history')) return _json({'history': []}, 200);
      fail('Unexpected employee print request: ${request.method} $path');
    });

    await open(tester, client, printFiles: files);
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    final printFile = find.text('Print employee file');
    expect(printFile, findsOneWidget);
    await tester.tap(printFile);
    await tester.pumpAndSettle();
    expect(find.textContaining('A PDF will include the employee profile'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(disciplinaryReads, 1);
    expect(files.saveCalls, 0);
    expect(
      find.text('You cannot read all employee records; no PDF was created.'),
      findsOneWidget,
    );
    expect(find.text('synthetic_forbidden'), findsNothing);
    expect(find.text(employeeNo), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
