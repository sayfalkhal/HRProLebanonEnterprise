import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/windows_file_dialog.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_documents.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _DocumentSession extends SessionController {
  @override
  String? build() => 'document-test-session';
}

class _FakeDocumentFiles implements EmployeeDocumentFiles {
  _FakeDocumentFiles({this.selected});
  final PickedEmployeeDocument? selected;
  String? savedName;
  List<int>? savedBytes;

  @override
  Future<PickedEmployeeDocument?> pick() async => selected;

  @override
  Future<void> save(String suggestedName, List<int> bytes) async {
    savedName = suggestedName;
    savedBytes = bytes;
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

  testWidgets('uploads a selected PDF with expiry and confidential note', (
    tester,
  ) async {
    final bytes = utf8.encode('%PDF-1.4\nSynthetic test document\n');
    final files = _FakeDocumentFiles(
      selected: PickedEmployeeDocument(
        name: 'synthetic-id.pdf',
        contentType: 'application/pdf',
        bytes: bytes,
      ),
    );
    Map<String, dynamic>? sent;
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/documents',
      );
      expect(request.headers['authorization'], 'Bearer document-test-session');
      expect(request.headers['if-match'], '5');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'document': {'id': 'document-id'},
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_DocumentSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          employeeDocumentFilesProvider.overrideWithValue(files),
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
                    builder: (_) => const EmployeeDocumentDialog(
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
    await tester.tap(find.text('Choose PDF or image'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '2030-06-30');
    await tester.enterText(find.byType(TextFormField).at(1), 'Synthetic note');
    await tester.tap(find.text('Save document'));
    await tester.pumpAndSettle();

    expect(sent?['file_name'], 'synthetic-id.pdf');
    expect(sent?['content_type'], 'application/pdf');
    expect(sent?['document_type'], 'national_id');
    expect(sent?['expires_on'], '2030-06-30');
    expect(sent?['note'], 'Synthetic note');
    expect(sent?['content_base64'], base64Encode(bytes));
    expect(tester.takeException(), isNull);
  });

  testWidgets('downloads a document and archives it with confirmation', (
    tester,
  ) async {
    final bytes = utf8.encode('%PDF-1.4\nSynthetic test document\n');
    final files = _FakeDocumentFiles();
    var archived = false;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer document-test-session');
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
      if (request.method == 'GET' && request.url.path.endsWith('/documents')) {
        return http.Response(
          jsonEncode({
            'documents': archived
                ? []
                : [
                    {
                      'id': 'document-id',
                      'expires_on': '2030-06-30',
                      'version': 1,
                      'created_at': '2026-11-30T12:00:00Z',
                      'metadata': {
                        'file_name': 'synthetic-id.pdf',
                        'content_type': 'application/pdf',
                        'document_type': 'national_id',
                        'note': 'Synthetic note',
                        'file_size': bytes.length,
                      },
                    },
                  ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/documents/document-id/content',
        );
        return http.Response(
          jsonEncode({
            'document': {
              'file_name': 'synthetic-id.pdf',
              'content_type': 'application/pdf',
              'content_base64': base64Encode(bytes),
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/documents/document-id/archive',
      );
      expect(request.headers['if-match'], '1');
      archived = true;
      return http.Response(
        '{}',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_DocumentSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          employeeDocumentFilesProvider.overrideWithValue(files),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeDocumentsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('synthetic-id.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('Download'));
    await tester.pumpAndSettle();
    expect(files.savedName, 'synthetic-id.pdf');
    expect(files.savedBytes, bytes);
    await tester.tap(find.byTooltip('Archive'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();

    expect(archived, isTrue);
    expect(
      find.text('There are no active documents for this employee.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('document access and actions follow the selected employee', (
    tester,
  ) async {
    final documentReads = <String>[];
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
                'can_manage_employees': false,
                'can_read_sensitive': false,
              },
              {
                'id': 'branch-b',
                'can_manage_employees': true,
                'can_read_sensitive': true,
              },
            ],
            'can_manage': false,
            'can_read_sensitive': false,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && request.url.path.endsWith('/documents')) {
        final employeeId = request.url.path.split('/')[5];
        documentReads.add(employeeId);
        return http.Response(
          jsonEncode({
            'documents': [
              {
                'id': 'document-$employeeId',
                'expires_on': '2030-06-30',
                'version': 1,
                'created_at': '2026-11-30T12:00:00Z',
                'metadata': {
                  'file_name': 'visible-employee.pdf',
                  'content_type': 'application/pdf',
                  'document_type': 'national_id',
                  'note': 'Synthetic scoped document',
                  'file_size': 20,
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_DocumentSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          employeeDocumentFilesProvider.overrideWithValue(_FakeDocumentFiles()),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const EmployeeDocumentsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(documentReads, isEmpty);
    expect(find.text('Sensitive-data permission is required to view documents.'), findsOneWidget);
    expect(find.text('visible-employee.pdf'), findsNothing);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Add document'),
      ).onPressed,
      isNull,
    );

    await tester.tap(find.byType(DropdownButtonFormField<EmployeeRecord>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-B').last);
    await tester.pumpAndSettle();
    expect(documentReads, ['branch-b-employee']);
    expect(find.text('visible-employee.pdf'), findsOneWidget);
    expect(find.byTooltip('Download'), findsOneWidget);
    expect(find.byTooltip('Archive'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Add document'),
      ).onPressed,
      isNotNull,
    );

    await tester.tap(find.byType(DropdownButtonFormField<EmployeeRecord>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-A').last);
    await tester.pumpAndSettle();
    expect(documentReads, ['branch-b-employee']);
    expect(find.text('Sensitive-data permission is required to view documents.'), findsOneWidget);
    expect(find.text('visible-employee.pdf'), findsNothing);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Add document'),
      ).onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });
}
