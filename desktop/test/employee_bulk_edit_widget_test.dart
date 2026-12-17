import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_directory.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends SessionController {
  @override
  String? build() => 'bulk-test-session';
}

http.Response _json(Object value, int code) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة الاختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });
  const idA = '10000000-0000-4000-a000-000000000001';
  const idB = '10000000-0000-4000-a000-000000000002';
  const idC = '10000000-0000-4000-a000-000000000003';

  testWidgets(
    'bulk edit previews, preserves existing fields, and reports conflicts',
    (tester) async {
      final records = [
        {
          'id': idA,
          'company_id': company.id,
          'employee_no': 'EMP-000001',
          'status': 'active',
          'hire_date': '2024-01-02',
          'branch_id': null,
          'organization_unit_id': null,
          'version': 3,
          'personal': {
            'name_ar': 'موظف اصطناعي أ',
            'name_en': 'Synthetic Employee A',
            'job_title': 'Clerk',
            'work_location': 'Beirut',
            'employment_type': 'full_time',
            'attendance_method': 'device',
            'dependents': 0,
            'education': [],
            'work_experience': [],
            'family_members': [],
            'emergency_contacts': [],
          },
        },
        {
          'id': idB,
          'company_id': company.id,
          'employee_no': 'EMP-000002',
          'status': 'active',
          'hire_date': '2024-02-03',
          'branch_id': null,
          'organization_unit_id': null,
          'version': 1,
          'personal': {
            'name_ar': 'موظف اصطناعي ب',
            'name_en': 'Synthetic Employee B',
            'job_title': 'Assistant',
            'work_location': 'Tripoli',
            'employment_type': 'part_time',
            'attendance_method': 'manual',
            'dependents': 0,
            'education': [],
            'work_experience': [],
            'family_members': [],
            'emergency_contacts': [],
          },
        },
      ];
      final requests = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        expect(request.headers['authorization'], 'Bearer bulk-test-session');
        if (request.method == 'GET') {
          return _json({
            'employees': records,
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }, 200);
        }
        expect(request.method, 'POST');
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/bulk',
        );
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['mode'], 'update');
        final rows = body['rows'] as List;
        expect(rows, hasLength(2));
        expect(rows.map((row) => row['employee_id']), [idA, idB]);
        expect(rows.map((row) => row['expected_version']), [3, 1]);
        expect(rows.every((row) => !row.containsKey('source_branch_id')), isTrue);
        expect(
          rows.map((row) => row['operation_id']).toSet(),
          hasLength(rows.length),
        );
        requests.add(body);
        if (requests.length == 1) {
          return _json({
            'error': 'forbidden',
            'employee_no': 'RAW_PRIVATE_RESPONSE_MARKER',
          }, 403);
        }
        return _json({
          'results': [
            {'row_index': 0, 'status': 'updated', 'employee_id': idA},
            {'row_index': 1, 'status': 'replayed', 'employee_id': idB},
          ],
        }, 200);
      });
      addTearDown(client.close);
      await tester.binding.setSurfaceSize(const Size(1024, 768));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith(_SignedIn.new),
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
            home: const EmployeeDirectoryPage(company: company),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('employee-select-$idA')));
      await tester.tap(find.byKey(const ValueKey('employee-select-$idB')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit selected (2)'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('bulk-job-title-checkbox')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('bulk-job-title')),
        'Senior Clerk',
      );
      await tester.tap(find.text('Review changes'));
      await tester.pumpAndSettle();
      expect(
        find.text('These changes will be applied to 2 employees.'),
        findsOneWidget,
      );
      expect(find.text('Senior Clerk'), findsOneWidget);
      expect(
        find.textContaining(
          'The server checks access for every employee before writing.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Apply to employees'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The batch could not be completed. Employee details are unavailable; you can retry.',
        ),
        findsOneWidget,
      );
      expect(find.text('RAW_PRIVATE_RESPONSE_MARKER'), findsNothing);
      expect(find.text('Updated 0 · conflicts 0 · invalid 0'), findsNothing);
      expect(requests, hasLength(1));

      await tester.tap(find.text('Apply to employees'));
      await tester.pumpAndSettle();

      expect(requests, hasLength(2));
      for (final body in requests) {
        final rows = body['rows'] as List;
        for (final row in rows) {
          final personal = row['personal'] as Map<String, dynamic>;
          expect(personal['job_title'], 'Senior Clerk');
          expect(personal['name_en'], startsWith('Synthetic Employee'));
          expect(personal['work_location'], isNotEmpty);
          expect(personal['employment_type'], anyOf('full_time', 'part_time'));
          expect(personal['attendance_method'], anyOf('device', 'manual'));
          expect(personal['education'], isEmpty);
          expect(row['hire_date'], isNotEmpty);
        }
      }
      expect(
        find.textContaining('Updated 2 · conflicts 0 · invalid 0'),
        findsOneWidget,
      );
      expect(find.text('Updated'), findsOneWidget);
      expect(find.text('Previous update confirmed'), findsOneWidget);
      final firstIds = (requests.first['rows'] as List)
          .map((row) => row['operation_id'])
          .toList();
      expect(
        (requests.last['rows'] as List)
            .map((row) => row['operation_id'])
            .toList(),
        firstIds,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('replayed bulk failures stay failed with safe localized copy', (
    tester,
  ) async {
    final records = [
      for (var index = 0; index < 3; index++)
        {
          'id': [idA, idB, idC][index],
          'company_id': company.id,
          'employee_no': 'SAFE-UPDATE-0$index',
          'status': 'active',
          'hire_date': '2026-01-01',
          'branch_id': null,
          'organization_unit_id': null,
          'version': 1,
          'personal': {
            'name_ar': 'Synthetic employee $index',
            'name_en': 'Synthetic employee $index',
            'work_location': 'Synthetic office',
            'education': [],
          },
        },
    ];
    final requests = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return _json({
          'employees': records,
          'branches': [],
          'organization_units': [],
          'can_manage': true,
          'can_read_sensitive': true,
        }, 200);
      }
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/companies/company-id/employees/bulk');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['mode'], 'update');
      requests.add(body);
      return _json({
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
            'employee_id': idC,
          },
        ],
      }, 200);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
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
          home: const EmployeeDirectoryPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-select-$idA')));
    await tester.tap(find.byKey(const ValueKey('employee-select-$idB')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-select-$idC')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit selected (3)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bulk-job-title-checkbox')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('bulk-job-title')),
      'Synthetic reviewed title',
    );
    await tester.tap(find.text('Review changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply to employees'));
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(find.text('Updated 1 · conflicts 1 · invalid 1'), findsOneWidget);
    expect(find.text('Employee data is not valid for this update'), findsOneWidget);
    expect(find.text('Record changed; not updated'), findsOneWidget);
    expect(find.text('Previous update confirmed'), findsOneWidget);
    expect(find.text('invalid_employee'), findsNothing);
    expect(find.text('employee_conflict'), findsNothing);
    expect(find.text('replayed'), findsNothing);
    expect(find.text('RAW_PRIVATE_RESPONSE_MARKER'), findsNothing);
  });

  testWidgets('bulk edit over 500 employees sends no batch', (tester) async {
    final employees = List.generate(
      501,
      (index) => EmployeeRecord.fromJson({
        'id': 'f3000000-0000-4000-a000-${index.toString().padLeft(12, '0')}',
        'employee_no': 'LIMIT-${index.toString().padLeft(3, '0')}',
        'status': 'active',
        'hire_date': '2026-01-01',
        'version': 1,
        'branch_id': null,
        'organization_unit_id': null,
        'personal': {'name_ar': 'Synthetic limit employee $index'},
      }),
    );
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return _json({}, 200);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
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
          home: Scaffold(
            body: EmployeeBulkEditDialog(
              company: company,
              employees: employees,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('bulk-job-title-checkbox')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('bulk-job-title')),
      'Synthetic title',
    );
    await tester.tap(find.text('Review changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply to employees'));
    await tester.pumpAndSettle();

    expect(
      find.text('The batch limit is 500 employees. Select fewer employees.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('bulk-edit-results-summary')), findsNothing);
    expect(requests, 0);
  });

  testWidgets('bulk edit requires a selected field before review', (
    tester,
  ) async {
    final employee = EmployeeRecord.fromJson({
      'id': idA,
      'employee_no': 'SAFE-NO-FIELD',
      'status': 'active',
      'hire_date': '2026-01-01',
      'version': 1,
      'branch_id': null,
      'organization_unit_id': null,
      'personal': {'name_ar': 'Synthetic employee'},
    });
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return _json({}, 200);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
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
          home: Scaffold(
            body: EmployeeBulkEditDialog(
              company: company,
              employees: [employee],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Review changes'));
    await tester.pumpAndSettle();

    expect(find.text('Choose at least one field to change.'), findsOneWidget);
    expect(find.text('Apply to employees'), findsNothing);
    expect(requests, 0);
  });

  testWidgets('bulk edit accepts exactly 500 employees', (tester) async {
    final employees = List.generate(
      500,
      (index) => EmployeeRecord.fromJson({
        'id': 'f4000000-0000-4000-a000-${index.toString().padLeft(12, '0')}',
        'employee_no': 'LIMIT-${index.toString().padLeft(3, '0')}',
        'status': 'active',
        'hire_date': '2026-01-01',
        'version': 1,
        'branch_id': null,
        'organization_unit_id': null,
        'personal': {'name_ar': 'Synthetic limit employee $index'},
      }),
    );
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect((body['rows'] as List), hasLength(500));
      return _json({
        'results': [
          for (var index = 0; index < 500; index++)
            {
              'row_index': index,
              'status': 'updated',
              'employee_id': employees[index].id,
            },
        ],
      }, 200);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_SignedIn.new),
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
          home: Scaffold(
            body: EmployeeBulkEditDialog(
              company: company,
              employees: employees,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('bulk-job-title-checkbox')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('bulk-job-title')),
      'Synthetic title',
    );
    await tester.tap(find.text('Review changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply to employees'));
    await tester.pumpAndSettle();

    expect(requests, 1);
    expect(
      find.textContaining('Updated 500 · conflicts 0 · invalid 0'),
      findsOneWidget,
    );
  });
}
