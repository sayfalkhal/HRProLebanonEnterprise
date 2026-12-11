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
  String? build() => 'onboarding-progress-test-session';
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _companyId = '123e4567-e89b-42d3-a456-426614174000';
const _branchId = '123e4567-e89b-42d3-a456-426614174001';
const _onboardingId = '123e4567-e89b-42d3-a456-426614174010';
const _taskOne = '123e4567-e89b-42d3-a456-426614174011';
const _taskTwo = '123e4567-e89b-42d3-a456-426614174012';

const _company = Company(
  _companyId,
  'SYN',
  {'ar': 'شركة اختبار', 'en': 'Synthetic company', 'fr': 'Société fictive'},
  canManageEmployees: true,
  canReadSensitive: true,
);

Map<String, dynamic> _task(String id, int position, String status, int version) => {
  'id': id,
  'position': position,
  'title': 'Task $position',
  'responsible_employee_id': '123e4567-e89b-42d3-a456-426614174020',
  'status': status,
  'version': version,
  'updated_at': '2026-12-11T12:00:00Z',
};

Map<String, dynamic> _onboarding({
  required String status,
  required int version,
  required int expectedTaskCount,
  required List<Map<String, dynamic>> tasks,
}) => {
  'id': _onboardingId,
  'employee_id': '123e4567-e89b-42d3-a456-426614174030',
  'employee_no': 'TARGET',
  'branch_id': _branchId,
  'template_id': '123e4567-e89b-42d3-a456-426614174040',
  'template_version': 2,
  'status': status,
  'version': version,
  'expected_task_count': expectedTaskCount,
  'updated_at': '2026-12-11T12:00:00Z',
  'tasks': tasks,
};

Widget _app(http.Client transport) => ProviderScope(
  overrides: [sessionProvider.overrideWith(_OnboardingSession.new)],
  child: MaterialApp(
    locale: const Locale('en'),
    home: EmployeeOnboardingPage(
      company: _company,
      client: EmployeeOnboardingClient(
        HostClient(
          Uri.parse('https://onboarding-progress-test.example'),
          transport,
          allowLoopbackHttp: false,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('task transitions use current versions and completion waits for every expected task', (tester) async {
    final requests = <http.Request>[];
    final record = _onboarding(
      status: 'started',
      version: 5,
      expectedTaskCount: 2,
      tasks: [
        _task(_taskOne, 1, 'pending', 1),
        _task(_taskTwo, 2, 'pending', 1),
      ],
    );
    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path.endsWith('/onboarding/templates')) {
        return _json({'templates': []});
      }
      if (request.method == 'GET' && request.url.path.endsWith('/onboardings')) {
        return _json({'onboardings': [record]});
      }
      if (request.method == 'GET' && request.url.path.endsWith('/employees')) {
        return _json({'employees': [], 'branches': [], 'can_manage': true, 'can_read_sensitive': true});
      }
      if (request.method == 'POST' && request.url.path.contains('/tasks/')) {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        final id = request.url.path.contains(_taskOne) ? _taskOne : _taskTwo;
        final task = (record['tasks'] as List<Map<String, dynamic>>)
            .firstWhere((item) => item['id'] == id);
        if (payload['expected_version'] != task['version'] ||
            !((task['status'] == 'pending' && payload['status'] == 'in_progress') ||
                (task['status'] == 'in_progress' && payload['status'] == 'completed'))) {
          return _json({'error': 'onboarding_conflict'}, 409);
        }
        task['status'] = payload['status'];
        task['version'] = (task['version'] as int) + 1;
        return _json({'task': {
          'onboarding_id': _onboardingId,
          'task_id': id,
          'status': task['status'],
          'version': task['version'],
          'updated_at': '2026-12-11T12:01:00Z',
        }});
      }
      if (request.method == 'POST' && request.url.path.endsWith('/complete')) {
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        final tasks = record['tasks'] as List<Map<String, dynamic>>;
        if (payload['expected_version'] != record['version'] ||
            tasks.length != record['expected_task_count'] ||
            tasks.any((task) => task['status'] != 'completed')) {
          return _json({'error': 'onboarding_conflict'}, 409);
        }
        record['status'] = 'completed';
        record['version'] = (record['version'] as int) + 1;
        return _json({'onboarding': {
          'id': _onboardingId,
          'status': 'completed',
          'version': record['version'],
          'updated_at': '2026-12-11T12:02:00Z',
        }});
      }
      return _json({'error': 'not_found'}, 404);
    });
    addTearDown(transport.close);

    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('TARGET').last);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('onboarding-complete-$_onboardingId')), findsNothing);
    expect(find.byKey(ValueKey('onboarding-task-complete-$_taskOne')), findsNothing);

    await tester.tap(find.byKey(ValueKey('onboarding-task-in-progress-$_taskOne')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('onboarding-task-complete-$_taskOne')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('onboarding-task-in-progress-$_taskTwo')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('onboarding-complete-$_onboardingId')), findsNothing);
    await tester.tap(find.byKey(ValueKey('onboarding-task-complete-$_taskTwo')));
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('onboarding-complete-$_onboardingId')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('onboarding-complete-$_onboardingId')));
    await tester.pumpAndSettle();

    final transitions = requests.where((request) => request.url.path.contains('/tasks/')).toList();
    expect(transitions, hasLength(4));
    expect(transitions.map((request) => request.headers['x-operation-id']).every((id) => id?.isNotEmpty ?? false), isTrue);
    expect(transitions.map((request) => jsonDecode(request.body)['expected_version']).toList(), [1, 2, 1, 2]);
    expect(transitions.map((request) => jsonDecode(request.body)['status']).toList(), [
      'in_progress', 'completed', 'in_progress', 'completed',
    ]);
    final completion = requests.singleWhere((request) => request.url.path.endsWith('/complete'));
    expect(completion.url.path, '/v1/companies/$_companyId/onboardings/$_onboardingId/complete');
    expect(completion.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(completion.body), {'expected_version': 5});
    expect(record['status'], 'completed');
    expect(record['version'], 6);
    expect(tester.takeException(), isNull);
  });

  testWidgets('completion stays unavailable when expected task count is not met', (tester) async {
    final transport = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/onboarding/templates')) {
        return _json({'templates': []});
      }
      if (request.method == 'GET' && request.url.path.endsWith('/onboardings')) {
        return _json({'onboardings': [_onboarding(
          status: 'started',
          version: 3,
          expectedTaskCount: 3,
          tasks: [_task(_taskOne, 1, 'completed', 3), _task(_taskTwo, 2, 'completed', 3)],
        )]});
      }
      if (request.method == 'GET' && request.url.path.endsWith('/employees')) {
        return _json({'employees': [], 'branches': [], 'can_manage': true, 'can_read_sensitive': true});
      }
      return _json({'error': 'unexpected_write'}, 409);
    });
    addTearDown(transport.close);

    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('TARGET').last);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('onboarding-complete-$_onboardingId')), findsNothing);
    expect(find.byKey(ValueKey('onboarding-task-in-progress-$_taskOne')), findsNothing);
    expect(find.byKey(ValueKey('onboarding-task-complete-$_taskOne')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
