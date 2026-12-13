import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/windows_file_dialog.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_import_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _ImportSession extends SessionController {
  @override
  String? build() => 'import-test-session';
}

class _FixedWorkbook implements EmployeeWorkbookFiles {
  const _FixedWorkbook(this.bytes);
  final List<int> bytes;

  @override
  Future<PickedEmployeeWorkbook?> pick() async =>
      PickedEmployeeWorkbook(name: 'synthetic-employees.xlsx', bytes: bytes);
}

class _SequenceWorkbook implements EmployeeWorkbookFiles {
  _SequenceWorkbook(this.workbooks);
  final List<PickedEmployeeWorkbook> workbooks;
  var _next = 0;

  @override
  Future<PickedEmployeeWorkbook?> pick() async =>
      workbooks[_next < workbooks.length ? _next++ : workbooks.length - 1];
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  testWidgets('previews a workbook and imports only its valid employee rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('employee_no'),
      TextCellValue('hire_date'),
      TextCellValue('name_ar'),
      TextCellValue('email'),
    ]);
    sheet.appendRow([
      TextCellValue('EMP-102'),
      TextCellValue('2024-04-12'),
      TextCellValue('سارة يوسف'),
      TextCellValue('sara@example.invalid'),
    ]);
    sheet.appendRow([
      TextCellValue('EMP-102'),
      TextCellValue('2024-04-13'),
      TextCellValue('علي حسن'),
      TextCellValue('ali@example.invalid'),
    ]);
    sheet.appendRow([
      TextCellValue('EMP-103'),
      TextCellValue('2024-04-14'),
      TextCellValue('مريم حسن'),
      TextCellValue('sara@example.invalid'),
    ]);
    sheet.appendRow([
      TextCellValue('EMP-104'),
      TextCellValue('2024-04-15'),
      TextCellValue('ليلى حسن'),
      TextCellValue('layla@example.invalid'),
    ]);
    final bytes = workbook.save()!;
    final requests = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer import-test-session');
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/bulk',
      );
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['mode'], 'create');
      final rows = body['rows'] as List;
      expect(rows, hasLength(1));
      final row = rows.single as Map<String, dynamic>;
      expect(row['operation_id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(row['employee_no'], 'EMP-104');
      expect(row['hire_date'], '2024-04-15');
      expect(
        (row['personal'] as Map<String, dynamic>)['name_ar'],
        'ليلى حسن',
      );
      expect(
        (row['personal'] as Map<String, dynamic>)['email'],
        'layla@example.invalid',
      );
      requests.add(body);
      return http.Response(
        jsonEncode({
          'results': [
            {'row_index': 0, 'status': 'created', 'employee_id': 'synthetic-employee'},
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    final host = HostClient(
      Uri.parse('https://server200:8788'),
      client,
      allowLoopbackHttp: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(host),
          employeeWorkbookFilesProvider.overrideWithValue(
            _FixedWorkbook(bytes),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: true),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    expect(find.text('سارة يوسف'), findsOneWidget);
    expect(find.text('Ready: 1 · Needs correction: 3'), findsOneWidget);
    expect(
      find.textContaining('Duplicate number or email in this workbook'),
      findsNWidgets(3),
    );
    await tester.tap(find.text('Import 1 valid rows'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    expect(find.text('Import complete: 1 added, 0 failed.'), findsOneWidget);
  });

  testWidgets('invalid preview-only workbook sends no employee creates', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('employee_no'),
      TextCellValue('hire_date'),
      TextCellValue('name_ar'),
    ]);
    sheet.appendRow([
      TextCellValue('EMP-BAD-01'),
      TextCellValue('2024-02-30'),
      TextCellValue('موظف اصطناعي'),
    ]);
    var createRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path == '/v1/companies/company-id/employees') {
        createRequests++;
      }
      return http.Response(
        jsonEncode({'error': 'unexpected_request'}),
        500,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    final host = HostClient(
      Uri.parse('https://server200:8788'),
      client,
      allowLoopbackHttp: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(host),
          employeeWorkbookFilesProvider.overrideWithValue(
            _FixedWorkbook(workbook.save()!),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: true),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    expect(find.text('Ready: 0 · Needs correction: 1'), findsOneWidget);
    expect(find.text('Invalid hire date'), findsOneWidget);

    final importButton = find.ancestor(
      of: find.text('Import 0 valid rows'),
      matching: find.byType(FilledButton),
    );
    expect(importButton, findsOneWidget);
    expect(tester.widget<FilledButton>(importButton).onPressed, isNull);
    await tester.tap(find.text('Import 0 valid rows'));
    await tester.pumpAndSettle();
    expect(createRequests, 0);
  });

  testWidgets('users without employee permission cannot submit valid rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('hire_date'),
      TextCellValue('name_ar'),
    ]);
    sheet.appendRow([
      TextCellValue('2026-01-01'),
      TextCellValue('Synthetic permission row'),
    ]);
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          employeeWorkbookFilesProvider.overrideWithValue(
            _FixedWorkbook(workbook.save()!),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: false),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    expect(find.text('Ready: 1 · Needs correction: 0'), findsOneWidget);
    final importButton = find.ancestor(
      of: find.text('Import 1 valid rows'),
      matching: find.byType(FilledButton),
    );
    expect(tester.widget<FilledButton>(importButton).onPressed, isNull);
    expect(requests, 0);
  });

  testWidgets('formula preview errors send no employee creates', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('employee_no'),
      TextCellValue('hire_date'),
      TextCellValue('name_ar'),
    ]);
    sheet.appendRow([
      TextCellValue('FORMULA-01'),
      TextCellValue('2024-04-12'),
      FormulaCellValue('1+1'),
    ]);
    var createRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path == '/v1/companies/company-id/employees') {
        createRequests++;
      }
      return http.Response(
        jsonEncode({'error': 'unexpected_request'}),
        500,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    final host = HostClient(
      Uri.parse('https://server200:8788'),
      client,
      allowLoopbackHttp: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(host),
          employeeWorkbookFilesProvider.overrideWithValue(
            _FixedWorkbook(workbook.save()!),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: true),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    expect(find.text('Ready: 0 · Needs correction: 1'), findsOneWidget);
    expect(find.text('Formula cells are not imported'), findsOneWidget);
    final importButton = find.ancestor(
      of: find.text('Import 0 valid rows'),
      matching: find.byType(FilledButton),
    );
    expect(importButton, findsOneWidget);
    expect(tester.widget<FilledButton>(importButton).onPressed, isNull);
    await tester.tap(find.text('Import 0 valid rows'));
    await tester.pumpAndSettle();
    expect(createRequests, 0);
  });

  testWidgets('unreadable workbook sends no employee creates', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var createRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path == '/v1/companies/company-id/employees') {
        createRequests++;
      }
      return http.Response(
        jsonEncode({'error': 'unexpected_request'}),
        500,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    final host = HostClient(
      Uri.parse('https://server200:8788'),
      client,
      allowLoopbackHttp: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(host),
          employeeWorkbookFilesProvider.overrideWithValue(
            const _FixedWorkbook([0]),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: true),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not open the file. Choose a valid XLSX workbook.'),
      findsOneWidget,
    );
    expect(createRequests, 0);
  });

  testWidgets('batch import retries one bounded request with stable IDs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    List<int> workbookBytes(List<(String, String)> employees) {
      final workbook = Excel.createExcel();
      final sheet = workbook[workbook.getDefaultSheet()!];
      sheet.appendRow([
        TextCellValue('employee_no'),
        TextCellValue('hire_date'),
        TextCellValue('name_ar'),
      ]);
      for (final employee in employees) {
        sheet.appendRow([
          TextCellValue(employee.$1),
          TextCellValue('2026-02-01'),
          TextCellValue(employee.$2),
        ]);
      }
      return workbook.save()!;
    }

    final firstBytes = workbookBytes([
      ('IMP-001', 'Synthetic import one'),
      ('IMP-002', 'Synthetic import two'),
    ]);
    final secondBytes = workbookBytes([('IMP-NEW', 'Synthetic new preview')]);
    final requestBodies = <Map<String, dynamic>>[];
    var requestNumber = 0;
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/bulk',
      );
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['mode'], 'create');
      final rows = body['rows'] as List;
      requestNumber++;
      expect(
        rows.map((row) => row['employee_no']),
        requestNumber <= 5 ? ['IMP-001', 'IMP-002'] : ['IMP-NEW'],
      );
      expect(rows.every((row) => row.containsKey('operation_id')), isTrue);
      expect(
        rows.map((row) => row['operation_id']).toSet(),
        hasLength(rows.length),
      );
      requestBodies.add(body);
      switch (requestNumber) {
        case 1:
          throw const SocketException('synthetic transport detail');
        case 2:
          return http.Response(
            jsonEncode({
              'error': 'forbidden',
              'employee_no': 'RAW_PRIVATE_RESPONSE_MARKER',
            }),
            403,
            headers: {'content-type': 'application/json'},
          );
        case 3:
          return http.Response(
            jsonEncode({'error': 'synthetic_transaction_abort'}),
            503,
            headers: {'content-type': 'application/json'},
          );
        case 4:
          return http.Response(
            jsonEncode({'results': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        case 5:
          return http.Response(
            jsonEncode({
              'results': [
                {'row_index': 0, 'status': 'replayed', 'employee_id': 'synthetic-a'},
                {'row_index': 1, 'status': 'created', 'employee_id': 'synthetic-b'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        default:
          return http.Response(
            jsonEncode({
              'results': [
                {'row_index': 0, 'status': 'created', 'employee_id': 'synthetic-new'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
      }
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          employeeWorkbookFilesProvider.overrideWithValue(
            _SequenceWorkbook([
              PickedEmployeeWorkbook(name: 'synthetic-first.xlsx', bytes: firstBytes),
              PickedEmployeeWorkbook(name: 'synthetic-second.xlsx', bytes: secondBytes),
            ]),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: true),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    for (var attempt = 0; attempt < 4; attempt++) {
      await tester.tap(
        find.text(attempt == 0 ? 'Import 2 valid rows' : 'Retry batch'),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The batch could not be completed. Row details are unavailable; you can retry.',
        ),
        findsOneWidget,
      );
      expect(find.text('RAW_PRIVATE_RESPONSE_MARKER'), findsNothing);
      expect(find.text('synthetic_transaction_abort'), findsNothing);
      expect(find.text('Import complete: 0 added, 0 failed.'), findsNothing);
    }
    expect(requestBodies, hasLength(4));
    final firstIds = (requestBodies.first['rows'] as List)
        .map((row) => row['operation_id'])
        .toList();
    for (final body in requestBodies.skip(1)) {
      expect(
        (body['rows'] as List).map((row) => row['operation_id']).toList(),
        firstIds,
      );
    }

    await tester.tap(find.text('Retry batch'));
    await tester.pumpAndSettle();
    expect(requestBodies, hasLength(5));
    expect(find.text('Import complete: 2 added, 0 failed.'), findsOneWidget);
    expect(find.text('Added'), findsNWidgets(2));
    expect(requestBodies[4]['rows'], requestBodies.first['rows']);

    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic new preview'), findsOneWidget);
    await tester.tap(find.text('Import 1 valid rows'));
    await tester.pumpAndSettle();
    expect(requestBodies, hasLength(6));
    final newId = ((requestBodies.last['rows'] as List).single
        as Map<String, dynamic>)['operation_id'];
    expect(firstIds.contains(newId), isFalse);
    expect(
      ((requestBodies.last['rows'] as List).single
          as Map<String, dynamic>)['employee_no'],
      'IMP-NEW',
    );
  });

  testWidgets('import result rows show only safe validation and conflict copy', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('employee_no'),
      TextCellValue('hire_date'),
      TextCellValue('name_ar'),
    ]);
    sheet.appendRow([
      TextCellValue('SAFE-INVALID'),
      TextCellValue('2026-02-01'),
      TextCellValue('Synthetic invalid row'),
    ]);
    sheet.appendRow([
      TextCellValue('SAFE-CONFLICT'),
      TextCellValue('2026-02-02'),
      TextCellValue('Synthetic conflict row'),
    ]);
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, '/v1/companies/company-id/employees/bulk');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['mode'], 'create');
      expect(
        (body['rows'] as List).map((row) => row['employee_no']),
        ['SAFE-INVALID', 'SAFE-CONFLICT'],
      );
      return http.Response(
        jsonEncode({
          'results': [
            {'row_index': 0, 'status': 'invalid', 'error': 'invalid'},
            {'row_index': 1, 'status': 'conflict', 'error': 'conflict'},
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          employeeWorkbookFilesProvider.overrideWithValue(
            _FixedWorkbook(workbook.save()!),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: true),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import 2 valid rows'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Import complete: 0 added, 2 failed.'), findsOneWidget);
    expect(find.text('The row data is invalid'), findsOneWidget);
    expect(
      find.text('This row could not be added because of a data conflict.'),
      findsOneWidget,
    );
    expect(find.text('invalid'), findsNothing);
    expect(find.text('conflict'), findsNothing);
  });

  testWidgets('replayed import failures stay failed with safe localized copy', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('employee_no'),
      TextCellValue('hire_date'),
      TextCellValue('name_ar'),
    ]);
    sheet.appendRow([
      TextCellValue('REPLAY-INVALID'),
      TextCellValue('2026-02-01'),
      TextCellValue('Synthetic replay invalid'),
    ]);
    sheet.appendRow([
      TextCellValue('REPLAY-CONFLICT'),
      TextCellValue('2026-02-02'),
      TextCellValue('Synthetic replay conflict'),
    ]);
    sheet.appendRow([
      TextCellValue('REPLAY-SUCCESS'),
      TextCellValue('2026-02-03'),
      TextCellValue('Synthetic replay success'),
    ]);
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, '/v1/companies/company-id/employees/bulk');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['mode'], 'create');
      expect((body['rows'] as List), hasLength(3));
      return http.Response(
        jsonEncode({
          'results': [
            {
              'row_index': 0,
              'status': 'replayed',
              'outcome': 'invalid',
              'error': 'invalid_employee',
              'details': 'RAW_PRIVATE_RESPONSE_MARKER',
            },
            {
              'row_index': 1,
              'status': 'replayed',
              'outcome': 'conflict',
              'error': 'employee_conflict',
              'details': 'RAW_PRIVATE_RESPONSE_MARKER',
            },
            {
              'row_index': 2,
              'status': 'replayed',
              'employee_id': 'synthetic-replayed-employee',
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          employeeWorkbookFilesProvider.overrideWithValue(
            _FixedWorkbook(workbook.save()!),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: true),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import 3 valid rows'));
    await tester.pumpAndSettle();

    expect(calls, 1);
    expect(find.text('Import complete: 1 added, 2 failed.'), findsOneWidget);
    expect(find.text('Added'), findsOneWidget);
    expect(find.text('The row data is invalid'), findsOneWidget);
    expect(
      find.text('This row could not be added because of a data conflict.'),
      findsOneWidget,
    );
    expect(find.text('invalid_employee'), findsNothing);
    expect(find.text('employee_conflict'), findsNothing);
    expect(find.text('replayed'), findsNothing);
    expect(find.text('RAW_PRIVATE_RESPONSE_MARKER'), findsNothing);
  });

  testWidgets('workbooks over row or column limits send no partial batch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('employee_no'),
      TextCellValue('hire_date'),
      TextCellValue('name_ar'),
    ]);
    for (var index = 0; index < 501; index++) {
      sheet.appendRow([
        TextCellValue('LIMIT-${index.toString().padLeft(3, '0')}'),
        TextCellValue('2026-02-01'),
        TextCellValue('Synthetic limit employee $index'),
      ]);
    }
    final wideWorkbook = Excel.createExcel();
    final wideSheet = wideWorkbook[wideWorkbook.getDefaultSheet()!];
    wideSheet.appendRow(
      List.generate(
        33,
        (index) => TextCellValue(
          index == 0 ? 'name_ar' : index == 1 ? 'hire_date' : 'unused_$index',
        ),
      ),
    );
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          employeeWorkbookFilesProvider.overrideWithValue(
            _SequenceWorkbook([
              PickedEmployeeWorkbook(
                name: 'too-many-rows.xlsx',
                bytes: workbook.save()!,
              ),
              PickedEmployeeWorkbook(
                name: 'too-many-columns.xlsx',
                bytes: wideWorkbook.save()!,
              ),
            ]),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: true),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    expect(
      find.text('The workbook exceeds 500 rows or 32 columns.'),
      findsOneWidget,
    );
    expect(requests, 0);
    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    expect(
      find.text('The workbook exceeds 500 rows or 32 columns.'),
      findsOneWidget,
    );
    expect(requests, 0);
  });

  testWidgets('workbooks over the file size limit are rejected', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_ImportSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          employeeWorkbookFilesProvider.overrideWithValue(
            _FixedWorkbook(List<int>.filled(5 * 1024 * 1024 + 1, 0)),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeImportDialog(company: company, canManage: true),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose Excel file'));
    await tester.pumpAndSettle();
    expect(find.text('The workbook must be 5 MB or smaller.'), findsOneWidget);
    expect(requests, 0);
  });

  test('batch client rejects row and encoded-body limits before sending', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);
    final host = HostClient(
      Uri.parse('https://server200:8788'),
      client,
      allowLoopbackHttp: false,
    );
    Map<String, Object?> row(int index, {int valueSize = 1}) => {
      'operation_id':
          'f1000000-0000-4000-a000-${index.toString().padLeft(12, '0')}',
      'employee_no': 'SYNTH-${index.toString().padLeft(3, '0')}',
      'hire_date': '2026-01-01',
      'personal': {'name_ar': List.filled(valueSize, 'X').join()},
    };

    await expectLater(
      host.batchEmployees(
        'synthetic-token',
        company.id,
        mode: 'create',
        rows: List.generate(501, row),
      ),
      throwsA(
        isA<HostError>().having((error) => error.code, 'code', 'batch_invalid'),
      ),
    );
    expect(requests, 0);

    for (final mode in ['create', 'update']) {
      final rows = List.generate(
        500,
        (index) => {
          ...row(index, valueSize: 18000),
          if (mode == 'update') ...{
            'employee_id':
                'f2000000-0000-4000-a000-${index.toString().padLeft(12, '0')}',
            'expected_version': 1,
          },
        },
      );
      await expectLater(
        host.batchEmployees(
          'synthetic-token',
          company.id,
          mode: mode,
          rows: rows,
        ),
        throwsA(
          isA<HostError>().having((error) => error.code, 'code', 'batch_too_large'),
        ),
      );
      expect(requests, 0);
    }
  });
}
