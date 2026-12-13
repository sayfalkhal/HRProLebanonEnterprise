import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_groups_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends SessionController {
  @override
  String? build() => 'employee-groups-test-session';
}

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const company = Company(
    'company-id',
    'LB01',
    {'ar': 'شركة الاختبار', 'en': 'Test company', 'fr': 'Société test'},
    canManageEmployees: true,
    canReadSensitive: true,
  );

  testWidgets('creates a group and records dated add and removal events', (
    tester,
  ) async {
    final groups = <Map<String, dynamic>>[];
    final events = <Map<String, dynamic>>[];
    var nextVersion = 1;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employee-groups') {
        return _json({'employee_groups': groups, 'can_manage': true}, 200);
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return _json({
          'employees': [
            {
              'id': 'employee-1',
              'company_id': company.id,
              'employee_no': 'E-001',
              'status': 'active',
              'hire_date': '2022-01-01',
              'version': nextVersion,
              'personal': {'first_name': 'Private name'},
              'can_manage': true,
              'can_read_sensitive': true,
            },
          ],
          'branches': [],
          'organization_units': [],
          'can_manage': true,
          'can_read_sensitive': true,
        }, 200);
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/employees/employee-1/employee-groups')) {
        return _json({'assignments': events}, 200);
      }
      if (request.method == 'POST' &&
          request.url.path == '/v1/companies/company-id/employee-groups') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final row = {
          ...body,
          'id': 'group-1',
          'company_id': company.id,
          'version': 1,
          'archived': false,
        };
        groups.add(row);
        return _json({'employee_group': row}, 201);
      }
      if (request.method == 'POST' &&
          request.url.path.endsWith('/employees/employee-1/employee-groups')) {
        expect(request.headers['if-match'], '$nextVersion');
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final group = groups.singleWhere(
          (row) => row['id'] == body['employee_group_id'],
        );
        final event = {
          'id': 'event-${events.length + 1}',
          'employee_group_id': body['employee_group_id'],
          'code': group['code'],
          'name_ar': group['name_ar'],
          'name_en': group['name_en'],
          'name_fr': group['name_fr'],
          'membership_active': body['membership_active'],
          'effective_from': body['effective_from'],
          'employee_version': ++nextVersion,
        };
        events.add(event);
        return _json({'assignment': event}, 201);
      }
      return _json({'error': 'unexpected request'}, 500);
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1024, 900));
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
          home: const EmployeeGroupsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('employee-groups-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Code *'), 'OPS');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Arabic name *'),
      'مجموعة العمليات',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'English name *'),
      'Operations group',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'French name *'),
      'Groupe opérations',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Operations group'), findsWidgets);
    expect(find.text('Private name'), findsNothing);
    expect(groups.single['code'], 'OPS');

    await tester.tap(
      find.byKey(const ValueKey('employee-group-membership-toggle-group-1')),
    );
    await tester.pumpAndSettle();
    expect(events, hasLength(1));
    expect(events.single['membership_active'], isTrue);
    expect(find.textContaining('Active membership'), findsOneWidget);

    final tomorrow = DateTime.now().add(const Duration(days: 1));
    await tester.tap(
      find.byKey(const ValueKey('employee-groups-effective-date')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('${tomorrow.day}').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('employee-group-membership-toggle-group-1')),
    );
    await tester.pumpAndSettle();
    expect(events, hasLength(2));
    expect(events.last['membership_active'], isFalse);
    expect(events.last['effective_from'], isNot(events.first['effective_from']));
    expect(find.textContaining('Membership ended'), findsOneWidget);
    expect(find.textContaining('Membership event history'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
