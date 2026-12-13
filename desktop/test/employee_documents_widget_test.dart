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
  _FakeDocumentFiles({this.selected, this.saveFailure});
  final PickedEmployeeDocument? selected;
  final Object? saveFailure;
  String? savedName;
  List<int>? savedBytes;
  var saveAttempts = 0;

  @override
  Future<PickedEmployeeDocument?> pick() async => selected;

  @override
  Future<void> save(String suggestedName, List<int> bytes) async {
    saveAttempts++;
    if (saveFailure != null) throw saveFailure!;
    savedName = suggestedName;
    savedBytes = bytes;
  }
}

http.Response _json(Object value, int status) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> _employeesResponse() => {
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
      'can_manage': true,
      'can_read_sensitive': true,
    },
  ],
  'branches': [],
  'organization_units': [],
  'can_manage': true,
  'can_read_sensitive': true,
};

Map<String, dynamic> _documentsResponse({required int fileSize}) => {
  'documents': [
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
        'file_size': fileSize,
      },
    },
  ],
};

Future<void> _pumpDocumentPage(
  WidgetTester tester, {
  required Company company,
  required http.Client client,
  required EmployeeDocumentFiles files,
  Locale locale = const Locale('en'),
}) async {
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
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: EmployeeDocumentsPage(company: company),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpUploadDialog(
  WidgetTester tester, {
  required Company company,
  required EmployeeRecord employee,
  required http.Client client,
  required EmployeeDocumentFiles files,
}) async {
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
                  builder: (_) => EmployeeDocumentDialog(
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
    canManage: true,
    canReadSensitive: true,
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

  testWidgets('rejects invalid file type, magic bytes and size before upload', (
    tester,
  ) async {
    final invalidFiles = [
      (
        label: 'unsupported file type',
        file: PickedEmployeeDocument(
          name: 'synthetic-note.txt',
          contentType: 'text/plain',
          bytes: utf8.encode('Synthetic text document'),
        ),
      ),
      (
        label: 'invalid PDF magic bytes',
        file: PickedEmployeeDocument(
          name: 'synthetic-id.pdf',
          contentType: 'application/pdf',
          bytes: utf8.encode('Not a PDF'),
        ),
      ),
      (
        label: 'file larger than the upload limit',
        file: PickedEmployeeDocument(
          name: 'synthetic-large.pdf',
          contentType: 'application/pdf',
          bytes: [
            0x25,
            0x50,
            0x44,
            0x46,
            0x2d,
            ...List<int>.filled(10 * 1024 * 1024 - 4, 0),
          ],
        ),
      ),
    ];

    for (final invalid in invalidFiles) {
      var mutationAttempts = 0;
      final client = MockClient((request) async {
        mutationAttempts++;
        return _json({'error': 'unexpected_mutation'}, 500);
      });
      addTearDown(client.close);
      await _pumpUploadDialog(
        tester,
        company: company,
        employee: employee,
        client: client,
        files: _FakeDocumentFiles(selected: invalid.file),
      );
      await tester.tap(find.text('Choose PDF or image'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save document'));
      await tester.pumpAndSettle();

      expect(mutationAttempts, 0, reason: invalid.label);
      expect(
        find.text(
          'This file cannot be uploaded. Choose a valid PDF, JPG or PNG up to 10 MB.',
        ),
        findsOneWidget,
        reason: invalid.label,
      );
      expect(tester.takeException(), isNull, reason: invalid.label);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('does not submit from a dialog without both permissions', (
    tester,
  ) async {
    var mutationAttempts = 0;
    final client = MockClient((request) async {
      mutationAttempts++;
      return _json({'error': 'unexpected_mutation'}, 500);
    });
    addTearDown(client.close);
    final restrictedEmployee = EmployeeRecord(
      id: employee.id,
      employeeNo: employee.employeeNo,
      status: employee.status,
      hireDate: employee.hireDate,
      version: employee.version,
      canManage: true,
      canReadSensitive: false,
    );
    final files = _FakeDocumentFiles(
      selected: PickedEmployeeDocument(
        name: 'synthetic-id.pdf',
        contentType: 'application/pdf',
        bytes: utf8.encode('%PDF-1.4\nSynthetic restricted fixture\n'),
      ),
    );

    await _pumpUploadDialog(
      tester,
      company: company,
      employee: restrictedEmployee,
      client: client,
      files: files,
    );
    await tester.tap(find.text('Choose PDF or image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save document'));
    await tester.pumpAndSettle();

    expect(mutationAttempts, 0);
    expect(find.byType(EmployeeDocumentDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('accepts a valid PDF at the 10 MiB upload limit', (tester) async {
    var mutationAttempts = 0;
    final client = MockClient((request) async {
      mutationAttempts++;
      expect(request.method, 'POST');
      return _json({'document': {'id': 'document-id'}}, 201);
    });
    addTearDown(client.close);
    final bytes = [
      0x25,
      0x50,
      0x44,
      0x46,
      0x2d,
      ...List<int>.filled(10 * 1024 * 1024 - 5, 0),
    ];

    await _pumpUploadDialog(
      tester,
      company: company,
      employee: employee,
      client: client,
      files: _FakeDocumentFiles(
        selected: PickedEmployeeDocument(
          name: 'synthetic-limit.pdf',
          contentType: 'application/pdf',
          bytes: bytes,
        ),
      ),
    );
    await tester.tap(find.text('Choose PDF or image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save document'));
    await tester.pumpAndSettle();

    expect(mutationAttempts, 1);
    expect(find.byType(EmployeeDocumentDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders the French document list and access-denied state', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return _json({
          'employees': [
            {
              'id': employee.id,
              'employee_no': employee.employeeNo,
              'status': employee.status,
              'hire_date': employee.hireDate,
              'version': employee.version,
              'branch_id': null,
              'personal': null,
              'can_manage': false,
              'can_read_sensitive': false,
            },
          ],
          'branches': [],
          'organization_units': [],
          'can_manage': false,
          'can_read_sensitive': false,
        }, 200);
      }
      return _json({'error': 'unexpected_request'}, 500);
    });
    addTearDown(client.close);

    await _pumpDocumentPage(
      tester,
      company: company,
      client: client,
      files: _FakeDocumentFiles(),
      locale: const Locale('fr'),
    );

    expect(find.text('Documents du personnel'), findsOneWidget);
    expect(
      find.text('L’accès aux données sensibles est requis pour consulter les documents.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Télécharger'), findsNothing);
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

  testWidgets('shows upload authorization and conflict errors once', (
    tester,
  ) async {
    final bytes = utf8.encode('%PDF-1.4\nSynthetic upload failure fixture\n');
    final outcomes = <http.Response>[
      _json({'error': 'unauthorized'}, 401),
      _json({'error': 'forbidden'}, 403),
      _json({'error': 'invalid_document'}, 400),
      _json({'error': 'employee_conflict'}, 409),
    ];
    var mutationAttempts = 0;
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/documents',
      );
      expect(request.headers['if-match'], '5');
      mutationAttempts++;
      return outcomes[mutationAttempts - 1];
    });
    addTearDown(client.close);
    final files = _FakeDocumentFiles(
      selected: PickedEmployeeDocument(
        name: 'synthetic-id.pdf',
        contentType: 'application/pdf',
        bytes: bytes,
      ),
    );
    await _pumpUploadDialog(
      tester,
      company: company,
      employee: employee,
      client: client,
      files: files,
    );
    await tester.tap(find.text('Choose PDF or image'));
    await tester.pumpAndSettle();

    const messages = [
      'Your session has ended. Sign in again.',
      'You do not have permission for this action.',
      'This file cannot be uploaded. Choose a valid PDF, JPG or PNG up to 10 MB.',
      'The employee record changed. Reopen it before uploading.',
    ];
    for (var index = 0; index < messages.length; index++) {
      await tester.tap(find.text('Save document'));
      await tester.pumpAndSettle();
      expect(mutationAttempts, index + 1);
      expect(find.text(messages[index]), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('reports local save failure separately from download', (
    tester,
  ) async {
    final bytes = utf8.encode('%PDF-1.4\nSynthetic download fixture\n');
    var contentRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return _json(_employeesResponse(), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/documents')) {
        return _json(_documentsResponse(fileSize: bytes.length), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/content')) {
        contentRequests++;
        return _json({
          'document': {
            'file_name': 'synthetic-id.pdf',
            'content_type': 'application/pdf',
            'content_base64': base64Encode(bytes),
          },
        }, 200);
      }
      return _json({'error': 'unexpected_request'}, 500);
    });
    addTearDown(client.close);
    final files = _FakeDocumentFiles(
      saveFailure: StateError('synthetic save failure'),
    );
    await _pumpDocumentPage(
      tester,
      company: company,
      client: client,
      files: files,
    );

    expect(find.text('synthetic-id.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('Download'));
    await tester.pumpAndSettle();

    expect(contentRequests, 1);
    expect(files.saveAttempts, 1);
    expect(files.savedName, isNull);
    expect(
      find.text(
        'Could not save the document to the selected location. Choose another location and try again.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Could not download the document. Check the connection and try again.',
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('download authorization and transport failures keep the row', (
    tester,
  ) async {
    final bytes = utf8.encode('%PDF-1.4\nSynthetic download failure fixture\n');
    for (final failure in ['authorization', 'transport']) {
      var contentRequests = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/employees') {
          return _json(_employeesResponse(), 200);
        }
        if (request.method == 'GET' && request.url.path.endsWith('/documents')) {
          return _json(_documentsResponse(fileSize: bytes.length), 200);
        }
        if (request.method == 'GET' && request.url.path.endsWith('/content')) {
          contentRequests++;
          if (failure == 'authorization') {
            return _json({'error': 'forbidden'}, 403);
          }
          throw const http.ClientException('synthetic transport failure');
        }
        return _json({'error': 'unexpected_request'}, 500);
      });
      addTearDown(client.close);
      final files = _FakeDocumentFiles();
      await _pumpDocumentPage(
        tester,
        company: company,
        client: client,
        files: files,
      );

      expect(find.text('synthetic-id.pdf'), findsOneWidget);
      await tester.tap(find.byTooltip('Download'));
      await tester.pumpAndSettle();

      expect(contentRequests, 1, reason: failure);
      expect(files.saveAttempts, 0, reason: failure);
      expect(files.savedBytes, isNull, reason: failure);
      expect(find.text('synthetic-id.pdf'), findsOneWidget, reason: failure);
      expect(
        find.text(
          failure == 'authorization'
              ? 'You do not have permission for this action.'
              : 'Could not download the document. Check the connection and try again.',
        ),
        findsOneWidget,
        reason: failure,
      );
      expect(tester.takeException(), isNull, reason: failure);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('localizes download denial and uses RTL in Arabic', (tester) async {
    final bytes = utf8.encode('%PDF-1.4\nSynthetic Arabic fixture\n');
    var contentRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return _json(_employeesResponse(), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/documents')) {
        return _json(_documentsResponse(fileSize: bytes.length), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/content')) {
        contentRequests++;
        return _json({'error': 'forbidden'}, 403);
      }
      return _json({'error': 'unexpected_request'}, 500);
    });
    addTearDown(client.close);
    final files = _FakeDocumentFiles();
    await _pumpDocumentPage(
      tester,
      company: company,
      client: client,
      files: files,
      locale: const Locale('ar'),
    );

    final title = find.text('وثائق الموظفين');
    expect(title, findsOneWidget);
    expect(Directionality.of(tester.element(title)), TextDirection.rtl);
    expect(find.text('synthetic-id.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('تنزيل'));
    await tester.pumpAndSettle();

    expect(contentRequests, 1);
    expect(files.saveAttempts, 0);
    expect(find.text('synthetic-id.pdf'), findsOneWidget);
    expect(find.text('ليس لديك صلاحية لهذا الإجراء.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('archive failures make one request and keep the row visible', (
    tester,
  ) async {
    final bytes = utf8.encode('%PDF-1.4\nSynthetic archive fixture\n');
    final failures = <http.Response>[
      _json({'error': 'employee_conflict'}, 409),
      _json({'error': 'forbidden'}, 403),
    ];
    var employeeReads = 0;
    var documentReads = 0;
    var archiveAttempts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        employeeReads++;
        return _json(_employeesResponse(), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/documents')) {
        documentReads++;
        return _json(_documentsResponse(fileSize: bytes.length), 200);
      }
      if (request.method == 'PATCH' &&
          request.url.path.endsWith('/documents/document-id/archive')) {
        archiveAttempts++;
        return failures[archiveAttempts - 1];
      }
      return _json({'error': 'unexpected_request'}, 500);
    });
    addTearDown(client.close);
    await _pumpDocumentPage(
      tester,
      company: company,
      client: client,
      files: _FakeDocumentFiles(),
    );
    expect(find.text('synthetic-id.pdf'), findsOneWidget);

    const failureMessages = [
      'The document changed and was not archived. It remains in the list; refresh before trying again.',
      'You do not have permission to archive this document. It remains in the list.',
    ];
    for (var index = 0; index < failureMessages.length; index++) {
      await tester.tap(find.byTooltip('Archive'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive').last);
      await tester.pumpAndSettle();

      expect(archiveAttempts, index + 1);
      expect(employeeReads, 1);
      expect(documentReads, 1);
      expect(find.text('synthetic-id.pdf'), findsOneWidget);
      expect(find.text(failureMessages[index]), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
