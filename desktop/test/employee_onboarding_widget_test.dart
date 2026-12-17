import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/employee_onboarding_client.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/presentation/employee_onboarding_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _OnboardingSession extends SessionController {
  @override
  String? build() => 'onboarding-test-session';
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _companyId = '123e4567-e89b-42d3-a456-426614174000';
const _branchA = '123e4567-e89b-42d3-a456-426614174001';
const _branchB = '123e4567-e89b-42d3-a456-426614174002';
const _targetEmployee = '123e4567-e89b-42d3-a456-426614174010';
const _assigneeOne = '123e4567-e89b-42d3-a456-426614174011';
const _assigneeTwo = '123e4567-e89b-42d3-a456-426614174012';
const _otherBranchEmployee = '123e4567-e89b-42d3-a456-426614174013';
const _inactiveEmployee = '123e4567-e89b-42d3-a456-426614174014';
const _templateId = '123e4567-e89b-42d3-a456-426614174020';

const _company = Company(
  _companyId,
  'SYN',
  {'ar': 'شركة اختبار', 'en': 'Synthetic company', 'fr': 'Société fictive'},
  canManageEmployees: true,
  canReadSensitive: true,
);

Map<String, dynamic> _employee({
  required String id,
  required String number,
  required String status,
  required String branch,
  required int version,
  bool archived = false,
}) => {
  'id': id,
  'employee_no': number,
  'status': status,
  'hire_date': '2024-01-01',
  'version': version,
  'branch_id': branch,
  'archived_at': archived ? '2025-01-01T00:00:00Z' : null,
  'personal': {'first_name': 'Synthetic', 'last_name': number},
  'can_manage': true,
  'can_read_sensitive': true,
};

Map<String, dynamic> _template({int version = 2}) => {
  'id': _templateId,
  'version': version,
  'name': 'Branch A onboarding',
  'branch_id': _branchA,
  'steps': [
    {'id': 'step-one', 'position': 1, 'title': 'Prepare workspace'},
    {'id': 'step-two', 'position': 2, 'title': 'Review policies'},
  ],
};

Widget _app({
  required http.Client transport,
  Company company = _company,
}) => ProviderScope(
  overrides: [sessionProvider.overrideWith(_OnboardingSession.new)],
  child: MaterialApp(
    locale: const Locale('en'),
    home: EmployeeOnboardingPage(
      company: company,
      client: EmployeeOnboardingClient(
        HostClient(
          Uri.parse('https://onboarding-test.example'),
          transport,
          allowLoopbackHttp: false,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('manager saves ordered title-only onboarding template', (tester) async {
    final requests = <http.Request>[];
    final templates = <Map<String, dynamic>>[];
    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/$_companyId/onboarding/templates') {
        return _json({'templates': templates});
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/$_companyId/employees') {
        return _json({'employees': [], 'branches': [], 'can_manage': true, 'can_read_sensitive': true});
      }
      if (request.method == 'POST' &&
          request.url.path == '/v1/companies/$_companyId/onboarding/templates') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final created = {
          ...body,
          'id': _templateId,
          'version': 1,
          'steps': [
            for (var i = 0; i < (body['steps'] as List).length; i++)
              {
                'id': 'step-$i',
                'position': i + 1,
                ...Map<String, dynamic>.from((body['steps'] as List)[i] as Map),
              },
          ],
        };
        templates.add(created);
        return _json({'template': created}, 201);
      }
      return _json({'error': 'not_found'}, 404);
    });
    addTearDown(transport.close);

    await tester.pumpWidget(_app(transport: transport));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('onboarding-template-name')),
      'Branch A onboarding',
    );
    await tester.enterText(
      find.byKey(const ValueKey('onboarding-task-title-0')),
      'Prepare workspace',
    );
    await tester.tap(find.byKey(const ValueKey('onboarding-add-task')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('onboarding-task-title-1')),
      'Review policies',
    );
    await tester.tap(find.byKey(const ValueKey('onboarding-save-template')));
    await tester.pumpAndSettle();

    final create = requests.singleWhere(
      (request) => request.method == 'POST',
    );
    expect(requests.every((request) => request.headers['authorization'] ==
        'Bearer onboarding-test-session'), isTrue);
    expect(create.headers['x-operation-id'], isNotEmpty);
    final body = jsonDecode(create.body) as Map<String, dynamic>;
    expect(body.keys.toSet(), {'name', 'branch_id', 'steps'});
    expect(body['name'], 'Branch A onboarding');
    expect(body['branch_id'], isNull);
    expect(body['steps'], [
      {'title': 'Prepare workspace'},
      {'title': 'Review policies'},
    ]);
    expect(find.text('Branch A onboarding'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('start pins versions and one same-branch active assignee per step', (tester) async {
    final requests = <http.Request>[];
    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/$_companyId/onboarding/templates') {
        return _json({'templates': [_template()]});
      }
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/$_companyId/employees') {
        return _json({
          'employees': [
            _employee(id: _targetEmployee, number: 'TARGET', status: 'active', branch: _branchA, version: 4),
            _employee(id: _assigneeOne, number: 'ASSIGNEE-1', status: 'active', branch: _branchA, version: 2),
            _employee(id: _assigneeTwo, number: 'ASSIGNEE-2', status: 'active', branch: _branchA, version: 3),
            _employee(id: _otherBranchEmployee, number: 'OTHER-BRANCH', status: 'active', branch: _branchB, version: 1),
            _employee(id: _inactiveEmployee, number: 'INACTIVE', status: 'terminated', branch: _branchA, version: 1),
          ],
          'branches': [
            {'id': _branchA, 'name': 'Branch A'},
            {'id': _branchB, 'name': 'Branch B'},
          ],
          'can_manage': true,
          'can_read_sensitive': true,
        });
      }
      if (request.method == 'POST' &&
          request.url.path == '/v1/companies/$_companyId/employees/$_targetEmployee/onboarding') {
        return _json({
          'onboarding': {
            'id': 'onboarding-id',
            'employee_id': _targetEmployee,
            'template_id': _templateId,
            'template_version': 2,
            'version': 1,
            'status': 'started',
            'tasks': [
              {'id': 'task-1', 'position': 1, 'title': 'Prepare workspace', 'responsible_employee_id': _assigneeOne, 'status': 'pending', 'version': 1},
              {'id': 'task-2', 'position': 2, 'title': 'Review policies', 'responsible_employee_id': _assigneeTwo, 'status': 'pending', 'version': 1},
            ],
          },
        }, 201);
      }
      return _json({'error': 'not_found'}, 404);
    });
    addTearDown(transport.close);

    await tester.pumpWidget(_app(transport: transport));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Branch A onboarding').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start for employee').last);
    await tester.pumpAndSettle();

    final employee = find.byKey(const ValueKey('onboarding-employee'));
    await tester.tap(employee);
    await tester.pumpAndSettle();
    expect(find.textContaining('OTHER-BRANCH'), findsNothing);
    expect(find.textContaining('INACTIVE'), findsNothing);
    await tester.tap(find.textContaining('TARGET').last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('onboarding-start'))).onPressed,
      isNull,
    );

    for (var index = 0; index < 2; index++) {
      await tester.tap(find.byKey(ValueKey('onboarding-assignee-$index')));
      await tester.pumpAndSettle();
      expect(find.textContaining('OTHER-BRANCH'), findsNothing);
      expect(find.textContaining('INACTIVE'), findsNothing);
      await tester.tap(find.textContaining(index == 0 ? 'ASSIGNEE-1' : 'ASSIGNEE-2').last);
      await tester.pumpAndSettle();
    }

    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('onboarding-start'))).onPressed,
      isNotNull,
    );
    await tester.tap(find.text('Start onboarding').last);
    await tester.pumpAndSettle();
    final start = requests.singleWhere(
      (request) => request.method == 'POST' &&
          request.url.path.endsWith('/onboarding'),
    );
    expect(start.headers['x-operation-id'], isNotEmpty);
    expect(
      start.url.path,
      '/v1/companies/$_companyId/employees/$_targetEmployee/onboarding',
    );
    final payload = jsonDecode(start.body) as Map<String, dynamic>;
    expect(payload, {
      'template_id': _templateId,
      'employee_version': 4,
      'template_version': 2,
      'responsible_employee_ids': [_assigneeOne, _assigneeTwo],
    });
    expect(find.textContaining('onboarding'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale start shows a conflict and keeps the assignment dialog open', (tester) async {
    final requests = <http.Request>[];
    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path.endsWith('/onboarding/templates')) {
        return _json({'templates': [_template()]});
      }
      if (request.method == 'GET' && request.url.path.endsWith('/employees')) {
        return _json({
          'employees': [
            _employee(id: _targetEmployee, number: 'TARGET', status: 'active', branch: _branchA, version: 4),
            _employee(id: _assigneeOne, number: 'ASSIGNEE-1', status: 'active', branch: _branchA, version: 2),
            _employee(id: _assigneeTwo, number: 'ASSIGNEE-2', status: 'active', branch: _branchA, version: 3),
          ],
          'branches': [],
          'can_manage': true,
          'can_read_sensitive': true,
        });
      }
      if (request.method == 'POST' && request.url.path.endsWith('/onboarding')) {
        return _json({'error': 'onboarding_conflict'}, 409);
      }
      return _json({'error': 'not_found'}, 404);
    });
    addTearDown(transport.close);

    await tester.pumpWidget(_app(transport: transport));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Branch A onboarding').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start for employee').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('onboarding-employee')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('TARGET').last);
    await tester.pumpAndSettle();
    for (var index = 0; index < 2; index++) {
      await tester.tap(find.byKey(ValueKey('onboarding-assignee-$index')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining(index == 0 ? 'ASSIGNEE-1' : 'ASSIGNEE-2').last);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('onboarding-start')));
    await tester.pumpAndSettle();

    expect(find.text('The record changed or is unavailable. Refresh the list.'), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding-employee')), findsOneWidget);
    final startRequests = requests.where(
      (request) => request.method == 'POST' && request.url.path.endsWith('/onboarding'),
    ).toList();
    expect(startRequests, hasLength(1));
    expect(startRequests.single.headers['x-operation-id'], isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('company without employee-management permission cannot create or start', (tester) async {
    final accessCases = [
      const Company(
        _companyId,
        'SYN',
        {'ar': 'شركة اختبار', 'en': 'Synthetic company', 'fr': 'Société fictive'},
        canManageEmployees: false,
        canReadSensitive: true,
      ),
      const Company(
        _companyId,
        'SYN',
        {'ar': 'شركة اختبار', 'en': 'Synthetic company', 'fr': 'Société fictive'},
        canManageEmployees: true,
        canReadSensitive: false,
      ),
    ];
    for (final accessCase in accessCases) {
      final requests = <http.Request>[];
      var writes = 0;
      final transport = MockClient((request) async {
        requests.add(request);
        if (request.method != 'GET') writes++;
        if (request.method == 'GET' && request.url.path.endsWith('/onboarding/templates')) {
          return _json({'templates': [_template()]});
        }
        if (request.method == 'GET' && request.url.path.endsWith('/employees')) {
          return _json({'employees': [], 'branches': [], 'can_manage': accessCase.canManageEmployees, 'can_read_sensitive': accessCase.canReadSensitive});
        }
        return _json({'error': 'forbidden'}, 403);
      });
      await tester.pumpWidget(
        _app(transport: transport, company: accessCase),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('onboarding-save-template')), findsNothing);
      expect(find.text('Start for employee'), findsNothing);
      expect(
        find.text('You do not have permission for this company or branch.'),
        findsOneWidget,
      );
      expect(requests, isEmpty);
      expect(writes, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      transport.close();
    }
  });
}
