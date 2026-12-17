import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/windows_file_dialog.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_contracts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _ContractSession extends SessionController {
  @override
  String? build() => 'contract-test-session';
}

class _MutableContractSession extends SessionController {
  _MutableContractSession(this.token);

  String? token;

  @override
  String? build() => token;

  void replaceToken(String? value) {
    token = value;
    state = value;
  }
}

Map<String, dynamic> _expiryResponse({
  int? noticeDays = 30,
  bool noticeDaysVisible = true,
  required List<Map<String, dynamic>> contracts,
  bool hasMore = false,
  String? nextCursor,
}) => {
  'notice_days': noticeDaysVisible ? noticeDays : null,
  'notice_days_visible': noticeDaysVisible,
  'contracts': contracts,
  'has_more': hasMore,
  'next_cursor': nextCursor,
};

Map<String, dynamic> _contractsTestEmployeeDirectoryResponse() => {
  'employees': [
    {
      'id': 'employee-id',
      'employee_no': 'EMP-TEST',
      'status': 'active',
      'hire_date': '2024-01-01',
      'version': 5,
      'branch_id': null,
      'organization_unit_id': null,
      'personal': null,
    },
  ],
  'branches': [],
  'organization_units': [],
  'can_manage': true,
  'can_read_sensitive': true,
};

class _ContractDocumentFiles implements EmployeeDocumentFiles {
  String? savedName;
  List<int>? savedBytes;

  @override
  Future<PickedEmployeeDocument?> pick() async => const PickedEmployeeDocument(
    name: 'signed-contract.pdf',
    contentType: 'application/pdf',
    bytes: [37, 80, 68, 70, 45, 115, 121, 110, 116, 104],
  );

  @override
  Future<void> save(String suggestedName, List<int> bytes) async {
    savedName = suggestedName;
    savedBytes = bytes;
  }
}

class _ContractPrintFiles implements EmployeePrintFiles {
  String? savedName;
  List<int>? savedBytes;

  @override
  Future<bool> saveAndOpen(String suggestedName, List<int> bytes) async {
    savedName = suggestedName;
    savedBytes = bytes;
    return true;
  }
}

class _FailingContractPrintFiles implements EmployeePrintFiles {
  var attempts = 0;

  @override
  Future<bool> saveAndOpen(String suggestedName, List<int> bytes) async {
    attempts++;
    throw StateError('Synthetic contract PDF save failure');
  }
}

Map<String, dynamic> _contractPageEmployeeResponse({
  int version = 5,
  bool canManage = true,
  bool canReadSensitive = true,
}) => {
  'employees': [
    {
      'id': 'employee-id',
      'employee_no': 'EMP-TEST',
      'status': 'active',
      'hire_date': '2024-01-01',
      'version': version,
      'branch_id': null,
      'organization_unit_id': null,
      'can_manage': canManage,
      'can_read_sensitive': canReadSensitive,
      'personal': {
        'name_ar': 'موظف اصطناعي',
        'name_en': 'Synthetic Employee',
        'name_fr': 'Employé synthétique',
      },
    },
  ],
  'branches': [],
  'organization_units': [],
  'can_manage': canManage,
  'can_read_sensitive': canReadSensitive,
};

Map<String, dynamic> _contractPageResponse({
  String status = 'draft',
  String approvalStatus = 'pending',
  int version = 2,
  bool canApprove = false,
  String terms = 'Synthetic contract terms',
  List<Map<String, dynamic>> signedDocuments = const [],
}) => {
  'contracts': [
    {
      'id': 'contract-id',
      'contract_type': 'fixed_term',
      'starts_on': '2025-01-01',
      'ends_on': '2026-12-31',
      'probation_ends_on': null,
      'status': status,
      'approval_status': approvalStatus,
      'can_approve': canApprove,
      'version': version,
      'created_at': '2025-01-01T12:00:00Z',
      'details': {
        'position_title': 'Synthetic Office Manager',
        'work_location': 'Synthetic Beirut office',
        'salary_amount': '3500.00',
        'salary_currency': 'LBP',
        'pay_frequency': 'monthly',
        'terms': terms,
      },
      'signed_documents': signedDocuments,
    },
  ],
};

Future<void> _pumpContractPage(
  WidgetTester tester,
  MockClient client, {
  required Company company,
  EmployeeDocumentFiles? documentFiles,
  EmployeePrintFiles? printFiles,
  SessionController Function()? sessionBuilder,
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(1000, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(
          sessionBuilder ?? _ContractSession.new,
        ),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://server200:8788'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
        if (documentFiles != null)
          employeeDocumentFilesProvider.overrideWithValue(documentFiles),
        if (printFiles != null)
          employeePrintFilesProvider.overrideWithValue(printFiles),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: EmployeeContractsPage(company: company),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });
  const employee = EmployeeRecord(
    id: 'employee-id',
    employeeNo: 'EMP-TEST',
    status: 'active',
    hireDate: '2024-01-01',
    version: 5,
  );

  testWidgets('saves encrypted-record contract fields through the API client', (
    tester,
  ) async {
    Map<String, dynamic>? sent;
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts',
      );
      expect(request.headers['authorization'], 'Bearer contract-test-session');
      expect(request.headers['if-match'], '5');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'contract': {'id': 'contract-id'},
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showDialog<bool>(
                    context: context,
                    builder: (_) => const EmployeeContractDialog(
                      company: company,
                      employee: employee,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    Future<void> enter(Key key, String value) async {
      final field = find.byKey(key);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    await enter(const ValueKey('contract-position-title'), 'Office Manager');
    await enter(
      const ValueKey('contract-work-location'),
      'Beirut synthetic test office',
    );
    await enter(const ValueKey('contract-salary-amount'), '3500.50');
    await enter(const ValueKey('contract-allowance-name-0'), 'Transport');
    await enter(const ValueKey('contract-allowance-amount-0'), '125.00');
    await enter(const ValueKey('contract-work-hours'), '40');
    await enter(const ValueKey('contract-annual-leave'), '15');
    await enter(
      const ValueKey('contract-work-schedule'),
      'Monday-Friday synthetic schedule',
    );
    await enter(const ValueKey('contract-terms'), 'Synthetic terms');
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.ensureVisible(find.text('Save contract'));
    await tester.tap(find.text('Save contract'));
    await tester.pumpAndSettle();

    expect(sent?['contract_type'], 'open_ended');
    expect(sent?['starts_on'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(sent?['ends_on'], isNull);
    expect(sent?['details']['position_title'], 'Office Manager');
    expect(sent?['details']['work_location'], 'Beirut synthetic test office');
    expect(sent?['details']['salary_amount'], '3500.50');
    expect(sent?['details']['salary_currency'], 'LBP');
    expect(sent?['details']['pay_frequency'], 'monthly');
    expect(sent?['details']['allowances'], [
      {'name': 'Transport', 'amount': '125.00'},
    ]);
    expect(sent?['details']['work_hours_per_week'], 40);
    expect(sent?['details']['annual_leave_days'], 15);
    expect(
      sent?['details']['work_schedule'],
      'Monday-Friday synthetic schedule',
    );
    expect(sent?['details']['terms'], 'Synthetic terms');
    expect(sent?['details']['signed'], false);
    expect(sent?['details']['submit_for_approval'], true);
    expect(tester.takeException(), isNull);
  });

  testWidgets('creates a commission-only contract without a fixed salary', (
    tester,
  ) async {
    Map<String, dynamic>? sent;
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts',
      );
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'contract': {'id': 'commission-contract-id'},
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showDialog<bool>(
                    context: context,
                    builder: (_) => const EmployeeContractDialog(
                      company: company,
                      employee: employee,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('contract-position-title')),
      'Commission Sales Agent',
    );
    await tester.tap(find.byKey(const ValueKey('contract-pay-frequency')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commission-only').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('no fixed base salary'), findsOneWidget);
    await tester.ensureVisible(find.text('Save contract'));
    await tester.tap(find.text('Save contract'));
    await tester.pumpAndSettle();
    expect(sent?['details']['position_title'], 'Commission Sales Agent');
    expect(sent?['details']['salary_amount'], isNull);
    expect(sent?['details']['salary_currency'], isNull);
    expect(sent?['details']['pay_frequency'], 'commission');
    expect(sent?['details']['allowances'], isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manager signs an approved draft contract after confirmation', (
    tester,
  ) async {
    var signed = false;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer contract-test-session');
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': employee.id,
                'employee_no': employee.employeeNo,
                'status': employee.status,
                'hire_date': employee.hireDate,
                'version': employee.version,
                'branch_id': null,
                'organization_unit_id': null,
                'personal': null,
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'contracts': [
              {
                'id': 'contract-id',
                'contract_type': 'open_ended',
                'starts_on': '2025-01-01',
                'ends_on': null,
                'probation_ends_on': null,
                'status': signed ? 'signed' : 'draft',
                'approval_status': 'approved',
                'can_approve': false,
                'version': signed ? 2 : 1,
                'created_at': '2025-01-01T12:00:00Z',
                'details': {
                  'position_title': 'Office Manager',
                  'work_location': 'Beirut',
                  'terms': 'Synthetic terms',
                  'signed': signed,
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts/contract-id/status',
      );
      expect(request.headers['if-match'], '1');
      expect(jsonDecode(request.body), {'status': 'signed'});
      signed = true;
      return http.Response(
        '{}',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Office Manager'), findsOneWidget);
    await tester.tap(find.byTooltip('Contract actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark signed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign'));
    await tester.pumpAndSettle();

    expect(signed, isTrue);
    expect(find.text('Signed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manager submits a draft contract for separate approval', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var submitted = false;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer contract-test-session');
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': employee.id,
                'employee_no': employee.employeeNo,
                'status': employee.status,
                'hire_date': employee.hireDate,
                'version': employee.version,
                'branch_id': null,
                'organization_unit_id': null,
                'personal': null,
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'contracts': [
              {
                'id': 'contract-id',
                'contract_type': 'open_ended',
                'starts_on': '2025-01-01',
                'ends_on': null,
                'probation_ends_on': null,
                'status': 'draft',
                'approval_status': submitted ? 'pending' : 'draft',
                'can_approve': false,
                'version': 1,
                'created_at': '2025-01-01T12:00:00Z',
                'details': {'position_title': 'Office Manager'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts/contract-id/approvals',
      );
      expect(jsonDecode(request.body), {'decision': 'submit', 'note': null});
      expect(request.headers['if-match'], '1');
      submitted = true;
      return http.Response(
        jsonEncode({
          'approval': {'approval_status': 'pending'},
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Submit for approval'));
    await tester.tap(find.text('Submit for approval'));
    await tester.pumpAndSettle();
    expect(submitted, isTrue);
    expect(find.text('Pending approval'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('separate contract approver approves a pending draft', (
    tester,
  ) async {
    var approved = false;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer contract-test-session');
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': employee.id,
                'employee_no': employee.employeeNo,
                'status': employee.status,
                'hire_date': employee.hireDate,
                'version': employee.version,
                'branch_id': null,
                'organization_unit_id': null,
                'personal': null,
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': false,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'contracts': [
              {
                'id': 'contract-id',
                'contract_type': 'open_ended',
                'starts_on': '2025-01-01',
                'ends_on': null,
                'probation_ends_on': null,
                'status': 'draft',
                'approval_status': approved ? 'approved' : 'pending',
                'can_approve': !approved,
                'version': 1,
                'created_at': '2025-01-01T12:00:00Z',
                'details': {'position_title': 'Office Manager'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts/contract-id/approvals',
      );
      expect(jsonDecode(request.body), {'decision': 'approve', 'note': null});
      approved = true;
      return http.Response(
        jsonEncode({
          'approval': {'approval_status': 'approved'},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Approve'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(approved, isTrue);
    expect(find.text('Approved'), findsOneWidget);
    expect(find.text('Contract actions'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('adds an amendment and shows the saved contract versions', (
    tester,
  ) async {
    var revisionSaved = false;
    Map<String, dynamic>? sentRevision;
    const details = {
      'position_title': 'Office Manager',
      'work_location': 'Beirut',
      'salary_amount': '2500.00',
      'salary_currency': 'USD',
      'pay_frequency': 'monthly',
      'allowances': [
        {'name': 'Transport', 'amount': '75.00'},
      ],
      'work_hours_per_week': 40,
      'annual_leave_days': 15,
      'work_schedule': 'Monday-Friday',
      'terms': 'Synthetic contract terms',
      'additional_clauses': '',
      'signed': false,
    };
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer contract-test-session');
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': employee.id,
                'employee_no': employee.employeeNo,
                'status': employee.status,
                'hire_date': employee.hireDate,
                'version': employee.version,
                'branch_id': null,
                'organization_unit_id': null,
                'personal': null,
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && request.url.path.endsWith('/revisions')) {
        return http.Response(
          jsonEncode({
            'revisions': [
              {
                'revision_no': 2,
                'revision_type': 'amendment',
                'effective_on': '2026-12-01',
                'contract_version': 2,
                'created_by': 'synthetic-user',
                'recorded_at': '2026-11-30T12:00:00Z',
                'summary': 'Synthetic contract adjustment',
                'details': {...details, 'salary_amount': '2600.00'},
              },
              {
                'revision_no': 1,
                'revision_type': 'original',
                'effective_on': '2025-01-01',
                'contract_version': 1,
                'created_by': 'synthetic-user',
                'recorded_at': '2025-01-01T12:00:00Z',
                'summary': null,
                'details': details,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'contracts': [
              {
                'id': 'contract-id',
                'contract_type': 'open_ended',
                'starts_on': '2025-01-01',
                'ends_on': null,
                'probation_ends_on': null,
                'status': 'draft',
                'version': revisionSaved ? 2 : 1,
                'created_at': '2025-01-01T12:00:00Z',
                'details': revisionSaved
                    ? {...details, 'salary_amount': '2600.00'}
                    : details,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts/contract-id/revisions',
      );
      expect(request.headers['if-match'], '1');
      sentRevision = jsonDecode(request.body) as Map<String, dynamic>;
      revisionSaved = true;
      return http.Response(
        jsonEncode({
          'revision': {
            'revision_no': 2,
            'revision_type': sentRevision!['revision_type'],
            'status': 'draft',
            'version': 2,
          },
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Amend'));
    await tester.pumpAndSettle();
    Future<void> enter(Key key, String value) async {
      final field = find.byKey(key);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    await enter(
      const ValueKey('contract-revision-summary'),
      'Synthetic contract adjustment',
    );
    await enter(const ValueKey('contract-revision-salary'), '2600.00');
    await enter(
      const ValueKey('contract-revision-terms'),
      'Updated synthetic terms',
    );
    await tester.ensureVisible(find.text('Save version'));
    await tester.tap(find.text('Save version'));
    await tester.pumpAndSettle();

    expect(sentRevision?['revision_type'], 'amendment');
    expect(sentRevision?['summary'], 'Synthetic contract adjustment');
    expect(sentRevision?['details']['salary_amount'], '2600.00');
    expect(find.textContaining('2600.00 USD'), findsOneWidget);
    await tester.tap(find.text('Version history'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic contract adjustment'), findsOneWidget);
    expect(find.textContaining('Original · 2025-01-01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'creates a linked renewal draft from a signed fixed-term contract',
    (tester) async {
      var renewalSaved = false;
      Map<String, dynamic>? sentRenewal;
      const details = {
        'position_title': 'Office Manager',
        'work_location': 'Beirut',
        'salary_amount': '2500.00',
        'salary_currency': 'USD',
        'pay_frequency': 'monthly',
        'allowances': <Map<String, String>>[],
        'work_hours_per_week': 40,
        'annual_leave_days': 15,
        'work_schedule': 'Monday-Friday',
        'terms': 'Synthetic contract terms',
        'additional_clauses': '',
        'signed': true,
      };
      final client = MockClient((request) async {
        expect(
          request.headers['authorization'],
          'Bearer contract-test-session',
        );
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/employees') {
          return http.Response(
            jsonEncode({
              'employees': [
                {
                  'id': employee.id,
                  'employee_no': employee.employeeNo,
                  'status': employee.status,
                  'hire_date': employee.hireDate,
                  'version': renewalSaved ? 6 : 5,
                  'branch_id': null,
                  'organization_unit_id': null,
                  'personal': null,
                },
              ],
              'branches': [],
              'organization_units': [],
              'can_manage': true,
              'can_read_sensitive': true,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'contracts': [
                {
                  'id': 'contract-id',
                  'contract_type': 'fixed_term',
                  'starts_on': '2025-01-01',
                  'ends_on': '2025-12-31',
                  'probation_ends_on': null,
                  'status': 'signed',
                  'version': 2,
                  'renewal_of': null,
                  'created_at': '2025-01-01T12:00:00Z',
                  'details': details,
                },
                if (renewalSaved)
                  {
                    'id': 'renewed-contract-id',
                    'contract_type': 'fixed_term',
                    'starts_on': '2026-01-01',
                    'ends_on': '2026-12-31',
                    'probation_ends_on': null,
                    'status': 'draft',
                    'version': 1,
                    'renewal_of': 'contract-id',
                    'created_at': '2025-12-20T12:00:00Z',
                    'details': {...details, 'signed': false},
                  },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.method, 'POST');
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/contracts/contract-id/renewals',
        );
        expect(request.headers['if-match'], '5');
        sentRenewal = jsonDecode(request.body) as Map<String, dynamic>;
        renewalSaved = true;
        return http.Response(
          jsonEncode({
            'contract': {
              'id': 'renewed-contract-id',
              'contract_type': 'fixed_term',
              'starts_on': sentRenewal!['starts_on'],
              'ends_on': sentRenewal!['ends_on'],
              'status': 'draft',
              'version': 1,
              'renewal_of': 'contract-id',
            },
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith(_ContractSession.new),
            hostProvider.overrideWithValue(
              HostClient(
                Uri.parse('https://server200:8788'),
                client,
                allowLoopbackHttp: false,
              ),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: const EmployeeContractsPage(company: company),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Renew contract'));
      await tester.pumpAndSettle();
      final endField = find.byKey(const ValueKey('contract-renewal-end'));
      await tester.ensureVisible(endField);
      await tester.enterText(endField, '2026-12-31');
      await tester.ensureVisible(find.text('Save renewal'));
      await tester.tap(find.text('Save renewal'));
      await tester.pumpAndSettle();

      expect(sentRenewal?['source_version'], 2);
      expect(sentRenewal?['starts_on'], '2026-01-01');
      expect(sentRenewal?['ends_on'], '2026-12-31');
      expect(sentRenewal?['details']['salary_amount'], '2500.00');
      await tester.dragUntilVisible(
        find.byKey(const ValueKey('contract-renewal-link')),
        find.byType(ListView).first,
        const Offset(0, -300),
      );
      expect(
        find.textContaining('Renewal of contract contract-id'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows expiring contracts and saves the company notice window', (
    tester,
  ) async {
    var noticeDays = 21;
    var savedWindow = false;
    final client = MockClient((request) async {
      if (request.headers['authorization'] != 'Bearer contract-test-session') {
        return http.Response('{}', 401);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': employee.id,
                'employee_no': employee.employeeNo,
                'status': employee.status,
                'hire_date': employee.hireDate,
                'version': employee.version,
                'branch_id': null,
                'organization_unit_id': null,
                'personal': null,
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/v1/companies/company-id/contract-expiries') {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'notice_days': noticeDays,
              'notice_days_visible': true,
              'contracts': [
                {
                  'employee_id': employee.id,
                  'employee_no': employee.employeeNo,
                  'contract_id': 'expiring-contract-id',
                  'contract_type': 'fixed_term',
                  'ends_on': '2026-12-21',
                  'days_remaining': 21,
                },
              ],
              'has_more': false,
              'next_cursor': null,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.method, 'PUT');
        expect(
          request.headers['x-operation-id'],
          matches(RegExp(r'^[0-9a-f-]{36}$')),
        );
        noticeDays =
            (jsonDecode(request.body) as Map<String, dynamic>)
                    .cast<String, dynamic>()['notice_days']
                as int;
        savedWindow = true;
        return http.Response(
          jsonEncode({'notice_days': noticeDays}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'contracts': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Contracts ending within 21 days'), findsOneWidget);
    expect(find.text('EMP-TEST · 2026-12-21'), findsOneWidget);
    await tester.tap(find.byTooltip('Change notice window'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('contract-expiry-notice-days')),
      '45',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(savedWindow, isTrue);
    expect(find.text('Contracts ending within 45 days'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('appends the next expiry page and disables loading while pending', (
    tester,
  ) async {
    final nextPage = Completer<http.Response>();
    var firstPageReads = 0;
    var nextPageReads = 0;
    final client = MockClient((request) async {
      if (request.headers['authorization'] != 'Bearer contract-test-session') {
        return http.Response('{}', 401);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractsTestEmployeeDirectoryResponse()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/employees/employee-id/contracts')) {
        return http.Response(jsonEncode({'contracts': []}), 200);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        expect(request.url.queryParameters['limit'], '100');
        final cursor = request.url.queryParameters['cursor'];
        if (cursor == null) {
          firstPageReads++;
          return http.Response(
            jsonEncode(
              _expiryResponse(
                contracts: [
                  {
                    'employee_id': 'employee-id',
                    'employee_no': 'EMP-PAGE-1',
                    'contract_id': 'synthetic-contract-1',
                    'contract_type': 'fixed_term',
                    'ends_on': '2026-12-21',
                    'days_remaining': 21,
                  },
                ],
                hasMore: true,
                nextCursor: 'page-two-cursor',
              ),
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(cursor, 'page-two-cursor');
        nextPageReads++;
        return nextPage.future;
      }
      return http.Response('{}', 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(firstPageReads, 1);
    expect(find.text('EMP-PAGE-1 · 2026-12-21'), findsOneWidget);

    await tester.ensureVisible(find.text('Load more'));
    await tester.tap(find.text('Load more'));
    await tester.pump();
    expect(nextPageReads, 1);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      tester.widget<TextButton>(find.widgetWithText(TextButton, 'Load more'))
          .onPressed,
      isNull,
    );

    nextPage.complete(
      http.Response(
        jsonEncode(
          _expiryResponse(
            contracts: [
              {
                'employee_id': 'employee-id',
                'employee_no': 'EMP-PAGE-2',
                'contract_id': 'synthetic-contract-2',
                'contract_type': 'fixed_term',
                'ends_on': '2027-01-15',
                'days_remaining': 46,
              },
            ],
            hasMore: false,
          ),
        ),
        200,
        headers: {'content-type': 'application/json'},
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('EMP-PAGE-1 · 2026-12-21'), findsOneWidget);
    expect(find.text('EMP-PAGE-2 · 2027-01-15'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'branch-only expiry access uses generic heading and hides notice settings',
    (tester) async {
      var contractReads = 0;
      var expiryReads = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/employees') {
          return http.Response(
            jsonEncode({
              'employees': [
                {
                  'id': 'branch-employee',
                  'employee_no': 'EMP-BRANCH',
                  'status': 'active',
                  'hire_date': '2024-01-01',
                  'version': 1,
                  'branch_id': 'branch-a',
                  'can_read_sensitive': false,
                  'personal': null,
                },
              ],
              'branches': [
                {
                  'id': 'branch-a',
                  'name': 'Branch A',
                  'can_manage_employees': false,
                  'can_read_sensitive': true,
                },
              ],
              'organization_units': [],
              'can_manage': false,
              'can_read_sensitive': false,
            }),
            200,
          );
        }
        if (request.method == 'GET' &&
            request.url.path.endsWith('/employees/branch-employee/contracts')) {
          contractReads++;
          return http.Response(jsonEncode({'contracts': []}), 200);
        }
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/contract-expiries') {
          expiryReads++;
          final cursor = request.url.queryParameters['cursor'];
          if (cursor == null) {
            return http.Response(
              jsonEncode(
                _expiryResponse(
                  noticeDays: null,
                  noticeDaysVisible: false,
                  contracts: [
                    {
                      'employee_id': 'branch-employee',
                      'employee_no': 'EMP-BRANCH-1',
                      'contract_id': 'branch-contract-1',
                      'contract_type': 'fixed_term',
                      'ends_on': '2026-12-21',
                      'days_remaining': 21,
                    },
                  ],
                  hasMore: true,
                  nextCursor: 'branch-cursor-2',
                ),
              ),
              200,
            );
          }
          expect(cursor, 'branch-cursor-2');
          return http.Response(
            jsonEncode(
              _expiryResponse(
                noticeDays: null,
                noticeDaysVisible: false,
                contracts: [
                  {
                    'employee_id': 'branch-employee',
                    'employee_no': 'EMP-BRANCH-2',
                    'contract_id': 'branch-contract-2',
                    'contract_type': 'fixed_term',
                    'ends_on': '2027-01-15',
                    'days_remaining': 46,
                  },
                ],
              ),
            ),
            200,
          );
        }
        return http.Response('{}', 404);
      });
      addTearDown(client.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith(_ContractSession.new),
            hostProvider.overrideWithValue(
              HostClient(
                Uri.parse('https://server200:8788'),
                client,
                allowLoopbackHttp: false,
              ),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: const EmployeeContractsPage(company: company),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Upcoming contract expiries'), findsOneWidget);
      expect(find.text('EMP-BRANCH-1 · 2026-12-21'), findsOneWidget);
      expect(find.byTooltip('Change notice window'), findsNothing);
      expect(find.byKey(const ValueKey('contract-expiry-notice-days')), findsNothing);
      expect(find.text('Contracts ending within 30 days'), findsNothing);
      expect(contractReads, 0);
      expect(expiryReads, 1);

      await tester.ensureVisible(find.text('Load more'));
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('EMP-BRANCH-1 · 2026-12-21'), findsOneWidget);
      expect(find.text('EMP-BRANCH-2 · 2027-01-15'), findsOneWidget);
      expect(expiryReads, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a generic expiry 403 clears rows and continuation state', (
    tester,
  ) async {
    final requestedCursors = <String?>[];
    var firstPageReads = 0;
    final client = MockClient((request) async {
      if (request.headers['authorization'] != 'Bearer contract-test-session') {
        return http.Response('{}', 401);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractsTestEmployeeDirectoryResponse()),
          200,
        );
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/employees/employee-id/contracts')) {
        return http.Response(jsonEncode({'contracts': []}), 200);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        final cursor = request.url.queryParameters['cursor'];
        requestedCursors.add(cursor);
        if (cursor == null && firstPageReads++ == 0) {
          return http.Response(
            jsonEncode(
              _expiryResponse(
                contracts: [
                  {
                    'employee_id': 'employee-id',
                    'employee_no': 'EMP-BEFORE-403',
                    'contract_id': 'synthetic-before-403',
                    'contract_type': 'fixed_term',
                    'ends_on': '2026-12-21',
                    'days_remaining': 21,
                  },
                ],
                hasMore: true,
                nextCursor: 'forbidden-page-cursor',
              ),
            ),
            200,
          );
        }
        if (cursor == 'forbidden-page-cursor') return http.Response('{}', 403);
        return http.Response(
          jsonEncode(
            _expiryResponse(
              contracts: [
                {
                  'employee_id': 'employee-id',
                  'employee_no': 'EMP-AFTER-REFRESH',
                  'contract_id': 'synthetic-after-refresh',
                  'contract_type': 'fixed_term',
                  'ends_on': '2027-01-15',
                  'days_remaining': 46,
                },
              ],
            ),
          ),
          200,
        );
      }
      return http.Response('{}', 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('EMP-BEFORE-403 · 2026-12-21'), findsOneWidget);
    await tester.ensureVisible(find.text('Load more'));
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();

    expect(find.text('EMP-BEFORE-403 · 2026-12-21'), findsNothing);
    expect(find.text('Upcoming contract expiries'), findsNothing);
    expect(find.text('Load more'), findsNothing);

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(requestedCursors, [null, 'forbidden-page-cursor', null]);
    expect(find.text('EMP-BEFORE-403 · 2026-12-21'), findsNothing);
    expect(find.text('EMP-AFTER-REFRESH · 2027-01-15'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps expiry rows after next-page failure and retries on demand', (
    tester,
  ) async {
    var nextPageReads = 0;
    final client = MockClient((request) async {
      if (request.headers['authorization'] != 'Bearer contract-test-session') {
        return http.Response('{}', 401);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractsTestEmployeeDirectoryResponse()),
          200,
        );
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/employees/employee-id/contracts')) {
        return http.Response(jsonEncode({'contracts': []}), 200);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        if (request.url.queryParameters['cursor'] == null) {
          return http.Response(
            jsonEncode(
              _expiryResponse(
                contracts: [
                  {
                    'employee_id': 'employee-id',
                    'employee_no': 'EMP-RETAINED',
                    'contract_id': 'synthetic-retained-contract',
                    'contract_type': 'fixed_term',
                    'ends_on': '2026-12-21',
                    'days_remaining': 21,
                  },
                ],
                hasMore: true,
                nextCursor: 'retry-cursor',
              ),
            ),
            200,
          );
        }
        expect(request.url.queryParameters['cursor'], 'retry-cursor');
        nextPageReads++;
        if (nextPageReads == 1) return http.Response('{}', 503);
        return http.Response(
          jsonEncode(
            _expiryResponse(
              contracts: [
                {
                  'employee_id': 'employee-id',
                  'employee_no': 'EMP-RETRIED',
                  'contract_id': 'synthetic-retried-contract',
                  'contract_type': 'fixed_term',
                  'ends_on': '2027-01-15',
                  'days_remaining': 46,
                },
              ],
            ),
          ),
          200,
        );
      }
      return http.Response('{}', 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Load more'));
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(nextPageReads, 1);
    expect(find.text('EMP-RETAINED · 2026-12-21'), findsOneWidget);
    expect(
      find.text(
        'Could not load contract expiry alerts. Refresh or try loading more again.',
      ),
      findsOneWidget,
    );
    expect(find.text('Load more'), findsOneWidget);

    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(nextPageReads, 2);
    expect(find.text('EMP-RETAINED · 2026-12-21'), findsOneWidget);
    expect(find.text('EMP-RETRIED · 2027-01-15'), findsOneWidget);
    expect(find.textContaining('Could not load contract expiry alerts.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('localizes expiry heading, load control and failure', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractsTestEmployeeDirectoryResponse()),
          200,
        );
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/employees/employee-id/contracts')) {
        return http.Response(jsonEncode({'contracts': []}), 200);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        if (request.url.queryParameters['cursor'] == null) {
          return http.Response(
            jsonEncode(
              _expiryResponse(
                noticeDays: null,
                noticeDaysVisible: false,
                contracts: [],
                hasMore: true,
                nextCursor: 'arabic-cursor',
              ),
            ),
            200,
          );
        }
        return http.Response('{}', 503);
      }
      return http.Response('{}', 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('العقود القادمة على الانتهاء'), findsOneWidget);
    expect(find.text('تحميل المزيد'), findsOneWidget);
    expect(find.byTooltip('تعديل المهلة'), findsNothing);

    await tester.ensureVisible(find.text('تحميل المزيد'));
    await tester.tap(find.text('تحميل المزيد'));
    await tester.pumpAndSettle();
    expect(
      find.text('تعذّر تحميل تنبيهات انتهاء العقود. حدّث الصفحة أو حاول تحميل المزيد مجدداً.'),
      findsOneWidget,
    );
    expect(find.text('تحميل المزيد'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('refresh with a new session discards a pending old page', (
    tester,
  ) async {
    final oldNextPage = Completer<http.Response>();
    final client = MockClient((request) async {
      final authorization = request.headers['authorization'];
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractsTestEmployeeDirectoryResponse()),
          200,
        );
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/employees/employee-id/contracts')) {
        return http.Response(jsonEncode({'contracts': []}), 200);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        final cursor = request.url.queryParameters['cursor'];
        if (authorization == 'Bearer session-one' && cursor == null) {
          return http.Response(
            jsonEncode(
              _expiryResponse(
                contracts: [
                  {
                    'employee_id': 'employee-id',
                    'employee_no': 'EMP-SESSION-ONE',
                    'contract_id': 'synthetic-session-one',
                    'contract_type': 'fixed_term',
                    'ends_on': '2026-12-21',
                    'days_remaining': 21,
                  },
                ],
                hasMore: true,
                nextCursor: 'old-session-cursor',
              ),
            ),
            200,
          );
        }
        if (authorization == 'Bearer session-one' &&
            cursor == 'old-session-cursor') {
          return oldNextPage.future;
        }
        if (authorization == 'Bearer session-two' && cursor == null) {
          return http.Response(
            jsonEncode(
              _expiryResponse(
                contracts: [
                  {
                    'employee_id': 'employee-id',
                    'employee_no': 'EMP-SESSION-TWO',
                    'contract_id': 'synthetic-session-two',
                    'contract_type': 'fixed_term',
                    'ends_on': '2027-01-15',
                    'days_remaining': 46,
                  },
                ],
              ),
            ),
            200,
          );
        }
      }
      return http.Response('{}', 404);
    });
    addTearDown(client.close);
    final session = _MutableContractSession('session-one');
    final container = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(() => session),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://server200:8788'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('EMP-SESSION-ONE · 2026-12-21'), findsOneWidget);

    await tester.ensureVisible(find.text('Load more'));
    await tester.tap(find.text('Load more'));
    await tester.pump();
    (container.read(sessionProvider.notifier) as _MutableContractSession)
        .replaceToken('session-two');
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('EMP-SESSION-TWO · 2027-01-15'), findsOneWidget);
    expect(find.text('EMP-SESSION-ONE · 2026-12-21'), findsNothing);

    oldNextPage.complete(
      http.Response(
        jsonEncode(
          _expiryResponse(
            contracts: [
              {
                'employee_id': 'employee-id',
                'employee_no': 'EMP-STALE-SESSION-ONE',
                'contract_id': 'synthetic-stale-session-one',
                'contract_type': 'fixed_term',
                'ends_on': '2027-02-01',
                'days_remaining': 63,
              },
            ],
          ),
        ),
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('EMP-SESSION-TWO · 2027-01-15'), findsOneWidget);
    expect(find.text('EMP-STALE-SESSION-ONE · 2027-02-01'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('attaches a signed PDF to the exact signed contract version', (
    tester,
  ) async {
    var attachmentSaved = false;
    final documentFiles = _ContractDocumentFiles();
    Map<String, dynamic>? sentAttachment;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': employee.id,
                'employee_no': employee.employeeNo,
                'status': employee.status,
                'hire_date': employee.hireDate,
                'version': attachmentSaved ? 6 : 5,
                'branch_id': null,
                'organization_unit_id': null,
                'personal': null,
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        return http.Response(
          jsonEncode(_expiryResponse(contracts: [])),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/signed-document-id/content')) {
        return http.Response(
          jsonEncode({
            'document': {
              'file_name': 'signed-contract.pdf',
              'content_base64': 'JVBERi1zeW50aA==',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'contracts': [
              {
                'id': 'contract-id',
                'contract_type': 'fixed_term',
                'starts_on': '2026-01-01',
                'ends_on': '2026-12-31',
                'status': 'signed',
                'approval_status': 'approved',
                'can_approve': false,
                'version': 2,
                'created_at': '2026-01-01T12:00:00Z',
                'details': {'position_title': 'Office Manager'},
                'signed_documents': attachmentSaved
                    ? [
                        {
                          'id': 'signed-document-id',
                          'contract_version': 2,
                          'version': 1,
                          'file_name': 'signed-contract.pdf',
                          'content_type': 'application/pdf',
                          'file_size': 10,
                        },
                      ]
                    : [],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts/contract-id/signed-file',
      );
      expect(request.headers['if-match'], '5');
      sentAttachment = jsonDecode(request.body) as Map<String, dynamic>;
      attachmentSaved = true;
      return http.Response(
        jsonEncode({
          'document': {'id': 'signed-document-id'},
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          employeeDocumentFilesProvider.overrideWithValue(documentFiles),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Attach signed copy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose PDF or image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save document'));
    await tester.pumpAndSettle();
    expect(attachmentSaved, isTrue);
    expect(sentAttachment?['document_type'], 'contract');
    expect(sentAttachment?['contract_version'], 2);
    expect(sentAttachment?['file_name'], 'signed-contract.pdf');
    expect(find.text('signed-contract.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('Download signed copy'));
    await tester.pumpAndSettle();
    expect(documentFiles.savedName, 'signed-contract.pdf');
    expect(documentFiles.savedBytes, [
      37,
      80,
      68,
      70,
      45,
      115,
      121,
      110,
      116,
      104,
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('prints a contract PDF in the selected language', (tester) async {
    final printFiles = _ContractPrintFiles();
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': employee.id,
                'employee_no': employee.employeeNo,
                'status': employee.status,
                'hire_date': employee.hireDate,
                'version': employee.version,
                'personal': {
                  'name_ar': 'موظف اصطناعي',
                  'name_en': 'Synthetic Employee',
                  'name_fr': 'Employé synthétique',
                },
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path ==
              '/v1/companies/company-id/employees/employee-id/contracts') {
        return http.Response(
          jsonEncode({
            'contracts': [
              {
                'id': 'contract-id',
                'contract_type': 'fixed_term',
                'starts_on': '2025-01-01',
                'ends_on': '2025-12-31',
                'probation_ends_on': '2025-03-01',
                'status': 'signed',
                'approval_status': 'approved',
                'version': 2,
                'details': {
                  'position_title': 'Office Manager',
                  'work_location': 'Beirut',
                  'salary_amount': '3500.00',
                  'salary_currency': 'LBP',
                  'pay_frequency': 'monthly',
                  'terms': 'Synthetic contract terms',
                  'additional_clauses': 'Synthetic additional clause',
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        jsonEncode(_expiryResponse(contracts: [])),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          employeePrintFilesProvider.overrideWithValue(printFiles),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Print contract'));
    await tester.pumpAndSettle();
    expect(find.text('French'), findsOneWidget);
    await tester.tap(find.text('French'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Contract PDF opened. Use the Print command in your PDF viewer.',
      ),
      findsOneWidget,
    );
    expect(printFiles.savedName, 'contract-EMP-TEST-contract-id-fr');
    expect(String.fromCharCodes(printFiles.savedBytes!.take(5)), '%PDF-');
    expect(printFiles.savedBytes!.length, greaterThan(1000));
    expect(tester.takeException(), isNull);
  });

  testWidgets('applies a saved company template to a new contract', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': employee.id,
                'employee_no': employee.employeeNo,
                'status': employee.status,
                'hire_date': employee.hireDate,
                'version': employee.version,
                'personal': null,
              },
            ],
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path ==
              '/v1/companies/company-id/employees/employee-id/contracts') {
        return http.Response(
          jsonEncode({'contracts': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        return http.Response(
          jsonEncode(_expiryResponse(contracts: [])),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(request.url.path, '/v1/companies/company-id/contract-templates');
      return http.Response(
        jsonEncode({
          'templates': [
            {
              'id': 'template-id',
              'version': 1,
              'name': 'Synthetic fixed-term template',
              'contract_type': 'fixed_term',
              'details': {
                'position_title': 'Synthetic office assistant',
                'work_location': 'Synthetic Beirut office',
                'salary_amount': '42000000.00',
                'salary_currency': 'LBP',
                'pay_frequency': 'monthly',
                'allowances': [
                  {'name': 'Transport', 'amount': '2500000.00'},
                ],
                'work_hours_per_week': 40,
                'annual_leave_days': 15,
                'work_schedule': 'Synthetic Monday to Friday',
                'terms': 'Synthetic saved terms',
                'additional_clauses': 'Synthetic saved clause',
              },
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add contract'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('contract-use-template')));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic fixed-term template'));
    await tester.pumpAndSettle();

    expect(
      find.text('Template: Synthetic fixed-term template'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('contract-position-title')),
          )
          .controller!
          .text,
      'Synthetic office assistant',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey('contract-salary-amount')),
          )
          .controller!
          .text,
      '42000000.00',
    );
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('contract-terms')))
          .controller!
          .text,
      'Synthetic saved terms',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('contract actions follow the selected employee branch scope', (
    tester,
  ) async {
    final contractReads = <String>[];
    var expiryReads = 0;
    var templateReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': 'branch-a-employee',
                'employee_no': 'EMP-A',
                'status': 'active',
                'hire_date': '2024-01-01',
                'version': 2,
                'branch_id': 'branch-a',
                'personal': null,
                'can_manage': false,
                'can_read_sensitive': false,
              },
              {
                'id': 'branch-b-employee',
                'employee_no': 'EMP-B',
                'status': 'active',
                'hire_date': '2024-01-02',
                'version': 3,
                'branch_id': 'branch-b',
                'personal': {'first_name': 'Visible', 'last_name': 'Person'},
                'can_manage': true,
                'can_read_sensitive': true,
              },
            ],
            'branches': [
              {
                'id': 'branch-a',
                'name': 'Branch A',
                'can_manage_employees': false,
                'can_read_sensitive': false,
              },
              {
                'id': 'branch-b',
                'name': 'Branch B',
                'can_manage_employees': true,
                'can_read_sensitive': true,
              },
            ],
            // Company-wide controls must remain unavailable to this branch user,
            // even while the selected row is manageable.
            'can_manage': false,
            'can_read_sensitive': false,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/contracts') &&
          !request.url.path.endsWith('/contract-templates')) {
        final employeeId = request.url.path.split('/')[5];
        contractReads.add(employeeId);
        return http.Response(
          jsonEncode({'contracts': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        expiryReads++;
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-templates') {
        templateReads++;
      }
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ContractSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeContractsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(contractReads, isEmpty);
    expect(find.text('Sensitive-data permission is required to view contract details.'), findsOneWidget);
    expect(find.text('Manage contract templates'), findsNothing);
    expect(find.textContaining('Contracts ending within'), findsNothing);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Add contract'),
      ).onPressed,
      isNull,
    );

    await tester.tap(find.byType(DropdownButtonFormField<EmployeeRecord>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-B · Visible Person').last);
    await tester.pumpAndSettle();
    expect(contractReads, ['branch-b-employee']);
    expect(find.text('EMP-B · Visible Person'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Add contract'),
      ).onPressed,
      isNotNull,
    );
    expect(find.text('Manage contract templates'), findsNothing);
    expect(expiryReads, 0);
    expect(templateReads, 0);

    await tester.tap(find.byType(DropdownButtonFormField<EmployeeRecord>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-A').last);
    await tester.pumpAndSettle();
    expect(contractReads, ['branch-b-employee']);
    expect(find.text('Sensitive-data permission is required to view contract details.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Add contract'),
      ).onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('separate contract approver rejects with the required note', (
    tester,
  ) async {
    var rejected = false;
    var rejectionRequests = 0;
    Map<String, dynamic>? sentDecision;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractPageEmployeeResponse(canManage: false)),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path ==
              '/v1/companies/company-id/employees/employee-id/contracts') {
        return http.Response(
          jsonEncode(
            _contractPageResponse(
              approvalStatus: rejected ? 'rejected' : 'pending',
              canApprove: !rejected,
              version: 3,
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode(_expiryResponse(contracts: [])),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts/contract-id/approvals',
      );
      expect(request.headers['if-match'], '3');
      rejectionRequests++;
      sentDecision = jsonDecode(request.body) as Map<String, dynamic>;
      rejected = true;
      return http.Response(
        jsonEncode({
          'approval': {'approval_status': 'rejected'},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    await _pumpContractPage(tester, client, company: company);

    expect(find.text('Reject'), findsOneWidget);
    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(find.text('Required note'), findsOneWidget);
    final rejectionDialog = find.byType(AlertDialog).last;
    await tester.tap(
      find.descendant(
        of: rejectionDialog,
        matching: find.text('Reject'),
      ),
    );
    await tester.pumpAndSettle();
    expect(sentDecision, isNull);
    expect(find.text('Rejection reason'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      'Synthetic review note: attach the missing schedule.',
    );
    await tester.tap(
      find.descendant(
        of: rejectionDialog,
        matching: find.text('Reject'),
      ),
    );
    await tester.pumpAndSettle();

    expect(sentDecision, {
      'decision': 'reject',
      'note': 'Synthetic review note: attach the missing schedule.',
    });
    expect(rejectionRequests, 1);
    expect(find.text('Rejected'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('terminates a signed contract after explicit confirmation', (
    tester,
  ) async {
    var terminated = false;
    var terminationRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractPageEmployeeResponse()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path ==
              '/v1/companies/company-id/employees/employee-id/contracts') {
        return http.Response(
          jsonEncode(
            _contractPageResponse(
              status: terminated ? 'terminated' : 'signed',
              approvalStatus: 'approved',
              version: 4,
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode(_expiryResponse(contracts: [])),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts/contract-id/status',
      );
      expect(request.headers['if-match'], '4');
      expect(jsonDecode(request.body), {'status': 'terminated'});
      terminationRequests++;
      terminated = true;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);
    await _pumpContractPage(tester, client, company: company);

    await tester.tap(find.byTooltip('Contract actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terminate contract'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Termination will be recorded in the audit history and cannot be reversed here.',
      ),
      findsOneWidget,
    );
    expect(terminationRequests, 0);
    final terminationDialog = find.byType(AlertDialog).last;
    await tester.tap(
      find.descendant(
        of: terminationDialog,
        matching: find.text('Terminate'),
      ),
    );
    await tester.pumpAndSettle();

    expect(terminationRequests, 1);
    expect(find.text('Terminated'), findsOneWidget);
    expect(find.byTooltip('Contract actions'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'refuses a stale signed-file upload without showing an attachment',
    (tester) async {
    final documentFiles = _ContractDocumentFiles();
    var uploadAttempts = 0;
    Map<String, dynamic>? sentAttachment;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractPageEmployeeResponse()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        return http.Response(
          jsonEncode(_expiryResponse(contracts: [])),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path ==
              '/v1/companies/company-id/employees/employee-id/contracts') {
        return http.Response(
          jsonEncode(
            _contractPageResponse(
              status: 'signed',
              approvalStatus: 'approved',
              version: 2,
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts/contract-id/signed-file',
      );
      expect(request.headers['if-match'], '5');
      uploadAttempts++;
      sentAttachment = jsonDecode(request.body) as Map<String, dynamic>;
      expect(sentAttachment?['contract_version'], 2);
      return http.Response(
        jsonEncode({'error': 'contract_version_conflict'}),
        409,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    await _pumpContractPage(
      tester,
      client,
      company: company,
      documentFiles: documentFiles,
    );

    await tester.tap(find.text('Attach signed copy'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose PDF or image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save document'));
    await tester.pumpAndSettle();

    expect(uploadAttempts, 1);
    expect(sentAttachment?['file_name'], 'signed-contract.pdf');
    expect(
      find.text('The employee record changed. Reopen it before uploading.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Signed copies'), findsNothing);
    expect(find.text('signed-contract.pdf'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not save a signed copy when its download fails', (
    tester,
  ) async {
    final documentFiles = _ContractDocumentFiles();
    var downloadAttempts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractPageEmployeeResponse()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        return http.Response(
          jsonEncode(_expiryResponse(contracts: [])),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path ==
              '/v1/companies/company-id/employees/employee-id/contracts') {
        return http.Response(
          jsonEncode(
            _contractPageResponse(
              status: 'signed',
              approvalStatus: 'approved',
              version: 2,
              signedDocuments: [
                {
                  'id': 'signed-document-id',
                  'contract_version': 2,
                  'version': 1,
                  'file_name': 'signed-contract.pdf',
                  'content_type': 'application/pdf',
                  'file_size': 10,
                },
              ],
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/documents/signed-document-id/content',
      );
      downloadAttempts++;
      return http.Response('synthetic download failure', 503);
    });
    addTearDown(client.close);
    await _pumpContractPage(
      tester,
      client,
      company: company,
      documentFiles: documentFiles,
    );

    await tester.tap(find.byTooltip('Download signed copy'));
    await tester.pumpAndSettle();

    expect(downloadAttempts, 1);
    expect(documentFiles.savedName, isNull);
    expect(documentFiles.savedBytes, isNull);
    expect(
      find.text(
        'Could not download the signed copy. Check access and connection.',
      ),
      findsOneWidget,
    );
    expect(find.text('signed-contract.pdf'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows an error when saving and opening the contract PDF fails', (
    tester,
  ) async {
    final printFiles = _FailingContractPrintFiles();
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode(_contractPageEmployeeResponse()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/contract-expiries') {
        return http.Response(
          jsonEncode(_expiryResponse(contracts: [])),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/contracts',
      );
      return http.Response(
        jsonEncode(
          _contractPageResponse(
            status: 'signed',
            approvalStatus: 'approved',
            version: 2,
          ),
        ),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    await _pumpContractPage(
      tester,
      client,
      company: company,
      printFiles: printFiles,
    );

    await tester.tap(find.byTooltip('Print contract'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('French'));
    await tester.pumpAndSettle();

    expect(printFiles.attempts, 1);
    expect(
      find.text('Could not create the contract PDF. Check fonts and save access.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Contract PDF opened. Use the Print command in your PDF viewer.',
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'discards a sensitive contract response after session access is revoked',
    (tester) async {
      final session = _MutableContractSession('authorized-contract-session');
      final pendingContracts = Completer<http.Response>();
      var pendingContractRequests = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/employees') {
          final permitted =
              request.headers['authorization'] ==
              'Bearer authorized-contract-session';
          return http.Response(
            jsonEncode(
              _contractPageEmployeeResponse(
                canManage: permitted,
                canReadSensitive: permitted,
              ),
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.method, 'GET');
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/contracts',
        );
        if (request.headers['authorization'] ==
            'Bearer authorized-contract-session') {
          pendingContractRequests++;
          return pendingContracts.future;
        }
        return http.Response(
          jsonEncode({'contracts': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);

      await _pumpContractPage(
        tester,
        client,
        company: company,
        sessionBuilder: () => session,
        settle: false,
      );
      for (
        var attempt = 0;
        attempt < 8 && pendingContractRequests == 0;
        attempt++
      ) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(pendingContractRequests, 1);

      session.replaceToken('revoked-contract-session');
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic contract terms'), findsNothing);

      pendingContracts.complete(
        http.Response(
          jsonEncode(
            _contractPageResponse(
              status: 'signed',
              approvalStatus: 'approved',
              terms: 'Confidential stale contract terms',
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Confidential stale contract terms'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
