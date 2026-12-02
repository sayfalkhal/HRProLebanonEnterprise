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
  String? build() => 'job-title-test-session';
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
  const activeTitleId = '30000000-0000-4000-a000-000000000001';
  const nextTitleId = '30000000-0000-4000-a000-000000000002';
  const archivedTitleId = '30000000-0000-4000-a000-000000000003';

  Map<String, Object?> title(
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
    String titleId,
    String code,
    String nameAr,
    String nameEn,
    String nameFr,
    String effectiveFrom,
    int employeeVersion,
  ) => {
    'id': id,
    'job_title_id': titleId,
    'code': code,
    'name_ar': nameAr,
    'name_en': nameEn,
    'name_fr': nameFr,
    'effective_from': effectiveFrom,
    'employee_version': employeeVersion,
  };

  Map<String, Object?> employeeRow({
    required String id,
    required int version,
    required String employeeNo,
    required Map<String, Object?> personal,
    Map<String, Object?>? currentAssignment,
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
    'job_title_assignment': currentAssignment,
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
    'creates with an active localized title in one employee request and keeps legacy title',
    (tester) async {
      Map<String, dynamic>? posted;
      var rows = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        expect(
          request.headers['authorization'],
          'Bearer job-title-test-session',
        );
        if (request.method == 'GET' &&
            request.url.path.endsWith('/job-titles')) {
          return _json({
            'job_titles': [
              title(
                activeTitleId,
                'OPS',
                'منسق العمليات',
                'Operations Coordinator',
                'Coordinateur des opérations',
              ),
              title(
                archivedTitleId,
                'OLD',
                'محلل سابق',
                'Archived Analyst',
                'Analyste archivé',
                archived: true,
              ),
            ],
            'can_manage': true,
          }, 200);
        }
        if (request.url.path.endsWith('/employees') &&
            request.method == 'GET') {
          return _json({
            'employees': rows,
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }, 200);
        }
        expect(request.method, 'POST');
        posted = jsonDecode(request.body) as Map<String, dynamic>;
        expect(
          request.headers['x-operation-id'],
          matches(RegExp(r'^[0-9a-f-]{36}$')),
        );
        final current = assignment(
          '40000000-0000-4000-a000-000000000001',
          activeTitleId,
          'OPS',
          'منسق العمليات',
          'Operations Coordinator',
          'Coordinateur des opérations',
          posted!['job_title_effective_from'] as String,
          1,
        );
        final record = employeeRow(
          id: '50000000-0000-4000-a000-000000000001',
          version: 1,
          employeeNo: 'EMP-000001',
          personal: Map<String, Object?>.from(posted!['personal'] as Map),
          currentAssignment: current,
        );
        rows = [record];
        return _json({'employee': record}, 201);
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
        'Synthetic Employee',
      );
      await tester.enterText(
        find.byKey(const ValueKey('employee-job-title')),
        'Legacy operator',
      );
      final selector = find.byKey(
        const ValueKey('employee-managed-job-title'),
      );
      await tester.ensureVisible(selector);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      expect(find.text('Archived Analyst · OLD'), findsNothing);
      await tester.tap(find.text('Operations Coordinator · OPS').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save employee'));
      await tester.tap(find.text('Save employee'));
      await tester.pumpAndSettle();

      expect(posted, isNotNull);
      expect(posted!['job_title_id'], activeTitleId);
      expect(posted!['job_title_effective_from'], posted!['hire_date']);
      expect(
        (posted!['personal'] as Map<String, dynamic>)['job_title'],
        'Legacy operator',
      );
      expect(find.text('Synthetic Employee'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'loads assignment history for edit, sends changed title atomically and displays current snapshot',
    (tester) async {
      final current = assignment(
        '40000000-0000-4000-a000-000000000002',
        activeTitleId,
        'OPS',
        'منسق العمليات',
        'Operations Coordinator',
        'Coordinateur des opérations',
        '2024-02-01',
        3,
      );
      final archivedHistory = assignment(
        '40000000-0000-4000-a000-000000000003',
        archivedTitleId,
        'OLD',
        'محلل سابق',
        'Archived Analyst',
        'Analyste archivé',
        '2022-05-15',
        2,
      );
      final personal = <String, Object?>{
        'name_ar': 'موظف اصطناعي',
        'name_en': 'Synthetic Employee',
        'job_title': 'Legacy operator',
      };
      final rows = <Map<String, dynamic>>[
        employeeRow(
          id: '50000000-0000-4000-a000-000000000002',
          version: 3,
          employeeNo: 'EMP-000002',
          personal: personal,
          currentAssignment: current,
        ),
      ];
      final updateBodies = <Map<String, dynamic>>[];
      var updatePath = '';
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('/job-titles')) {
          if (request.url.path.endsWith('/employees/50000000-0000-4000-a000-000000000002/job-titles')) {
            return _json({
              'assignments': [current, archivedHistory],
            }, 200);
          }
          return _json({
            'job_titles': [
              title(
                activeTitleId,
                'OPS',
                'منسق العمليات',
                'Operations Coordinator',
                'Coordinateur des opérations',
              ),
              title(
                nextTitleId,
                'LEAD',
                'قائد العمليات',
                'Operations Lead',
                'Responsable des opérations',
              ),
              title(
                archivedTitleId,
                'OLD',
                'محلل سابق',
                'Archived Analyst',
                'Analyste archivé',
                archived: true,
              ),
            ],
            'can_manage': true,
          }, 200);
        }
        if (request.method == 'GET' &&
            request.url.path.endsWith('/employees')) {
          return _json({
            'employees': rows,
            'branches': [],
            'organization_units': [],
            'can_manage': true,
            'can_read_sensitive': true,
          }, 200);
        }
        expect(request.method, 'PUT');
        updatePath = request.url.path;
        final updateBody = jsonDecode(request.body) as Map<String, dynamic>;
        updateBodies.add(updateBody);
        if (updateBodies.length == 1) {
          expect(request.headers['if-match'], '3');
          expect(updateBody.containsKey('job_title_id'), isFalse);
          expect(updateBody.containsKey('job_title_effective_from'), isFalse);
          final unchanged = employeeRow(
            id: rows.single['id'] as String,
            version: 4,
            employeeNo: rows.single['employee_no'] as String,
            personal: Map<String, Object?>.from(updateBody['personal'] as Map),
            currentAssignment: current,
          );
          rows[0] = unchanged;
          return _json({'employee': unchanged}, 200);
        }
        expect(request.headers['if-match'], '4');
        final effectiveFrom =
            updateBody['job_title_effective_from'] as String;
        final updated = employeeRow(
          id: rows.single['id'] as String,
          version: 5,
          employeeNo: rows.single['employee_no'] as String,
          personal: Map<String, Object?>.from(updateBody['personal'] as Map),
          currentAssignment: assignment(
            '40000000-0000-4000-a000-000000000004',
            nextTitleId,
            'LEAD',
            'قائد العمليات',
            'Operations Lead',
            'Responsable des opérations',
            effectiveFrom,
            5,
          ),
        );
        rows[0] = updated;
        return _json({'employee': updated}, 200);
      });

      await open(tester, client);
      await tester.tap(find.text('Synthetic Employee'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Employment Information'));
      await tester.pumpAndSettle();
      expect(find.text('Operations Coordinator · 2024-02-01'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit profile'));
      await tester.pumpAndSettle();
      expect(find.text('Archived Analyst · 2022-05-15'), findsOneWidget);
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(updateBodies, hasLength(1));
      expect(updateBodies.single.containsKey('job_title_id'), isFalse);
      expect(
        updateBodies.single.containsKey('job_title_effective_from'),
        isFalse,
      );

      await tester.tap(find.byType(PopupMenuButton<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit profile'));
      await tester.pumpAndSettle();
      final selector = find.byKey(
        const ValueKey('employee-managed-job-title'),
      );
      await tester.ensureVisible(selector);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      expect(find.text('Archived Analyst · OLD'), findsNothing);
      await tester.tap(find.text('Operations Lead · LEAD').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      expect(updatePath, endsWith('/employees/${rows.single['id']}'));
      expect(updateBodies, hasLength(2));
      expect(updateBodies.last['job_title_id'], nextTitleId);
      expect(
        updateBodies.last['job_title_effective_from'],
        matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
      );
      expect(
        (updateBodies.last['personal'] as Map<String, dynamic>)['job_title'],
        'Legacy operator',
      );
      await tester.tap(find.text('Synthetic Employee'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Employment Information'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Operations Lead · '), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('hides managed title picker when catalog is read-only', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/job-titles')) {
        return _json({
          'job_titles': [
            title(
              activeTitleId,
              'OPS',
              'منسق العمليات',
              'Operations Coordinator',
              'Coordinateur des opérations',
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
    expect(
      find.byKey(const ValueKey('employee-managed-job-title')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('employee-job-title')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fails closed when catalog access is forbidden', (tester) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/job-titles')) {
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
    expect(
      find.byKey(const ValueKey('employee-managed-job-title')),
      findsNothing,
    );
    expect(find.byType(SnackBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
