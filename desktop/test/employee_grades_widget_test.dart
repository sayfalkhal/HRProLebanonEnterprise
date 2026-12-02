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
  String? build() => 'grade-test-session';
}

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة الاختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });
  const firstGradeId = '60000000-0000-4000-a000-000000000001';
  const secondGradeId = '60000000-0000-4000-a000-000000000002';
  const archivedGradeId = '60000000-0000-4000-a000-000000000003';

  Map<String, Object?> grade(
    String id,
    String code,
    String ar,
    String en,
    String fr, {
    bool archived = false,
  }) => {
    'id': id,
    'company_id': company.id,
    'code': code,
    'name_ar': ar,
    'name_en': en,
    'name_fr': fr,
    'version': 1,
    'archived': archived,
  };

  Map<String, Object?> assignment(
    String id,
    String gradeId,
    String code,
    String nameAr,
    String nameEn,
    String nameFr,
    String effectiveFrom,
    int employeeVersion,
  ) => {
    'id': id,
    'grade_id': gradeId,
    'code': code,
    'name_ar': nameAr,
    'name_en': nameEn,
    'name_fr': nameFr,
    'effective_from': effectiveFrom,
    'employee_version': employeeVersion,
    'created_at': '${effectiveFrom}T12:00:00Z',
  };

  Map<String, Object?> employeeRow({
    required String id,
    required int version,
    required String employeeNo,
    required Map<String, Object?> personal,
    Map<String, Object?>? currentGrade,
  }) => {
    'id': id,
    'company_id': company.id,
    'employee_no': employeeNo,
    'status': 'active',
    'hire_date': '2021-01-10',
    'branch_id': null,
    'organization_unit_id': null,
    'version': version,
    'personal': personal,
    'job_title_assignment': null,
    'grade_assignment': currentGrade,
  };

  Widget app(HostClient client) => ProviderScope(
    overrides: [
      sessionProvider.overrideWith(_SignedIn.new),
      hostProvider.overrideWithValue(client),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: const EmployeeDirectoryPage(company: company),
    ),
  );

  Future<void> open(WidgetTester tester, MockClient client) async {
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      app(
        HostClient(
          Uri.parse('https://server200:8788'),
          client,
          allowLoopbackHttp: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'creates employee with active grade atomically and preserves the legacy title',
    (tester) async {
      Map<String, dynamic>? posted;
      var rows = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/job-titles') {
          return _json({'job_titles': [], 'can_manage': true}, 200);
        }
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/grades') {
          return _json({
            'grades': [
              grade(
                firstGradeId,
                'G1',
                'درجة فني أول',
                'Senior Technician',
                'Technicien senior',
              ),
              grade(
                archivedGradeId,
                'OLD',
                'درجة قديمة',
                'Archived Grade',
                'Grade archivé',
                archived: true,
              ),
            ],
            'can_manage': true,
          }, 200);
        }
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/employees') {
          return _json({
            'employees': rows,
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }, 200);
        }
        expect(request.method, 'POST');
        expect(
          request.url.path,
          '/v1/companies/company-id/employees',
        );
        posted = jsonDecode(request.body) as Map<String, dynamic>;
        expect(
          request.headers['x-operation-id'],
          matches(RegExp(r'^[0-9a-f-]{36}$')),
        );
        final currentGrade = assignment(
          '70000000-0000-4000-a000-000000000001',
          firstGradeId,
          'G1',
          'درجة فني أول',
          'Senior Technician',
          'Technicien senior',
          posted!['grade_effective_from'] as String,
          1,
        )..remove('created_at');
        final row = employeeRow(
          id: '80000000-0000-4000-a000-000000000001',
          version: 1,
          employeeNo: 'EMP-GRADE-001',
          personal: Map<String, Object?>.from(posted!['personal'] as Map),
          currentGrade: currentGrade,
        );
        rows = [row];
        return _json({'employee': row}, 201);
      });

      await open(tester, client);
      await tester.tap(find.text('Add employee'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('employee-name-ar')),
        'موظف تجريبي',
      );
      await tester.enterText(
        find.byKey(const ValueKey('employee-name-en')),
        'Synthetic Grade Employee',
      );
      await tester.enterText(
        find.byKey(const ValueKey('employee-job-title')),
        'Legacy operator',
      );
      final selector = find.byKey(
        const ValueKey('employee-managed-grade'),
      );
      await tester.ensureVisible(selector);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      expect(find.text('Archived Grade · OLD'), findsNothing);
      await tester.tap(find.text('Senior Technician · G1').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save employee'));
      await tester.tap(find.text('Save employee'));
      await tester.pumpAndSettle();

      expect(posted, isNotNull);
      expect(posted!['grade_id'], firstGradeId);
      expect(posted!['grade_effective_from'], posted!['hire_date']);
      expect(
        (posted!['personal'] as Map<String, dynamic>)['job_title'],
        'Legacy operator',
      );
      expect(find.text('Synthetic Grade Employee'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'loads immutable grade history, atomically changes grade, and shows the current snapshot',
    (tester) async {
      final current = assignment(
        '70000000-0000-4000-a000-000000000002',
        firstGradeId,
        'G1',
        'درجة فني أول',
        'Senior Technician',
        'Technicien senior',
        '2024-02-01',
        3,
      );
      final archivedHistory = assignment(
        '70000000-0000-4000-a000-000000000003',
        archivedGradeId,
        'OLD',
        'درجة قديمة',
        'Archived Grade',
        'Grade archivé',
        '2022-05-15',
        2,
      );
      final personal = <String, Object?>{
        'name_ar': 'موظف اصطناعي',
        'name_en': 'Synthetic Employee',
        'job_title': 'Legacy operator',
      };
      final rows = <Map<String, Object?>>[
        employeeRow(
          id: '80000000-0000-4000-a000-000000000002',
          version: 3,
          employeeNo: 'EMP-GRADE-002',
          personal: personal,
          currentGrade: Map<String, Object?>.from(current)
            ..remove('created_at'),
        ),
      ];
      final updateBodies = <Map<String, dynamic>>[];
      var updatePath = '';
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/job-titles') {
          return _json({'job_titles': [], 'can_manage': true}, 200);
        }
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/grades') {
          return _json({
            'grades': [
              grade(
                firstGradeId,
                'G1',
                'درجة فني أول',
                'Senior Technician',
                'Technicien senior',
              ),
              grade(
                secondGradeId,
                'G2',
                'درجة فني ثان',
                'Technician II',
                'Technicien II',
              ),
              grade(
                archivedGradeId,
                'OLD',
                'درجة قديمة',
                'Archived Grade',
                'Grade archivé',
                archived: true,
              ),
            ],
            'can_manage': true,
          }, 200);
        }
        if (request.method == 'GET' &&
            request.url.path == '/v1/companies/company-id/employees') {
          return _json({
            'employees': rows,
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }, 200);
        }
        if (request.method == 'GET' &&
            request.url.path.endsWith('/employees/80000000-0000-4000-a000-000000000002/grades')) {
          return _json({
            'assignments': [current, archivedHistory],
          }, 200);
        }
        if (request.method == 'GET' &&
            request.url.path.endsWith('/employees/80000000-0000-4000-a000-000000000002/job-titles')) {
          return _json({'assignments': []}, 200);
        }
        expect(request.method, 'PUT');
        updatePath = request.url.path;
        expect(request.headers['if-match'], '3');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        updateBodies.add(body);
        final effectiveFrom = body['grade_effective_from'] as String;
        final updated = employeeRow(
          id: rows.single['id'] as String,
          version: 4,
          employeeNo: rows.single['employee_no'] as String,
          personal: Map<String, Object?>.from(body['personal'] as Map),
          currentGrade: assignment(
            '70000000-0000-4000-a000-000000000004',
            secondGradeId,
            'G2',
            'درجة فني ثان',
            'Technician II',
            'Technicien II',
            effectiveFrom,
            4,
          )..remove('created_at'),
        );
        rows[0] = updated;
        return _json({'employee': updated}, 200);
      });

      await open(tester, client);
      await tester.tap(find.text('Synthetic Employee'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Employment Information'));
      await tester.pumpAndSettle();
      expect(find.text('Senior Technician · 2024-02-01'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit profile'));
      await tester.pumpAndSettle();
      expect(find.text('Archived Grade · 2022-05-15'), findsOneWidget);
      final selector = find.byKey(
        const ValueKey('employee-managed-grade'),
      );
      await tester.ensureVisible(selector);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      expect(find.text('Archived Grade · OLD'), findsNothing);
      await tester.tap(find.text('Technician II · G2').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      expect(updatePath, endsWith('/employees/${rows.single['id']}'));
      expect(updateBodies, hasLength(1));
      expect(updateBodies.single['grade_id'], secondGradeId);
      expect(
        updateBodies.single['grade_effective_from'],
        matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
      );
      expect(
        (updateBodies.single['personal'] as Map<String, dynamic>)['job_title'],
        'Legacy operator',
      );
      await tester.tap(find.text('Synthetic Employee'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Employment Information'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Technician II · '), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('keeps legacy title editing available for read-only grades', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/job-titles') {
        return _json({'job_titles': [], 'can_manage': true}, 200);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/grades') {
        return _json({
          'grades': [
            grade(
              firstGradeId,
              'G1',
              'درجة فني أول',
              'Senior Technician',
              'Technicien senior',
            ),
          ],
          'can_manage': false,
        }, 200);
      }
      return _json({
        'employees': [],
        'branches': [],
        'organization_units': [],
        'can_manage': true,
        'can_read_sensitive': true,
      }, 200);
    });

    await open(tester, client);
    await tester.tap(find.text('Add employee'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('employee-managed-grade')), findsNothing);
    expect(find.byKey(const ValueKey('employee-job-title')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fails closed when grade catalog access is forbidden', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/job-titles') {
        return _json({'job_titles': [], 'can_manage': true}, 200);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/grades') {
        return _json({'error': 'forbidden'}, 403);
      }
      return _json({
        'employees': [],
        'branches': [],
        'organization_units': [],
        'can_manage': true,
        'can_read_sensitive': true,
      }, 200);
    });

    await open(tester, client);
    await tester.tap(find.text('Add employee'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('employee-managed-grade')), findsNothing);
    expect(find.byKey(const ValueKey('employee-job-title')), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
