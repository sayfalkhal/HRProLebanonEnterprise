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
      final updates = <Map<String, dynamic>>[];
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
        expect(request.method, 'PUT');
        expect(request.headers['if-match'], isNotEmpty);
        expect(
          request.headers['x-operation-id'],
          matches(RegExp(r'^[0-9a-f-]{36}$')),
        );
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        updates.add(body);
        if (request.url.path.endsWith(idA)) {
          return _json({'error': 'employee_conflict'}, 409);
        }
        return _json({'employee': records[1]}, 200);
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
        find.textContaining('Each employee is saved separately'),
        findsOneWidget,
      );

      await tester.tap(find.text('Apply to employees'));
      await tester.pumpAndSettle();

      expect(updates, hasLength(2));
      for (final update in updates) {
        final personal = update['personal'] as Map<String, dynamic>;
        expect(personal['job_title'], 'Senior Clerk');
        expect(personal['name_en'], startsWith('Synthetic Employee'));
        expect(personal['work_location'], isNotEmpty);
        expect(personal['education'], isEmpty);
        expect(update['hire_date'], isNotEmpty);
      }
      expect(
        find.textContaining('Updated 1 · conflicts 1 · failed 0 · not sent 0'),
        findsOneWidget,
      );
      expect(find.text('Record changed; not updated'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
