import 'dart:convert';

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
      TextCellValue('sara@example.invalid'),
    ]);
    final bytes = workbook.save()!;
    var requests = 0;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer import-test-session');
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/companies/company-id/employees');
      expect(request.headers['x-operation-id'], isNotEmpty);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['employee_no'], 'EMP-102');
      expect(body['hire_date'], '2024-04-12');
      expect(
        (body['personal'] as Map<String, dynamic>)['name_ar'],
        'سارة يوسف',
      );
      expect(
        (body['personal'] as Map<String, dynamic>)['email'],
        'sara@example.invalid',
      );
      requests++;
      return http.Response(
        jsonEncode({
          'employee': {'id': 'synthetic-employee'},
        }),
        201,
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
    expect(find.text('Ready: 1 · Needs correction: 1'), findsOneWidget);
    expect(
      find.textContaining('Duplicate number or email in this workbook'),
      findsOneWidget,
    );
    await tester.tap(find.text('Import 1 valid rows'));
    await tester.pumpAndSettle();
    expect(requests, 1);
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
}
