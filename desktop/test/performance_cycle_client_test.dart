import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/performance_cycle_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _cycleId = 'c840b1a5-cb71-4f04-9e13-b065899fb147';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _cycle() => {
  'id': _cycleId,
  'branch_id': null,
  'title': 'Annual review 2026',
  'period_start': '2026-01-01',
  'period_end': '2026-12-31',
  'status': 'draft',
  'version': 1,
};

void main() {
  test('company list omits branch_id and branch list sends one exact scope', () async {
    final paths = <Uri>[];
    final client = MockClient((request) async {
      paths.add(request.url);
      return _json({
        'cycles': [_cycle()],
        'capabilities': {'can_read': true, 'can_manage': false},
      });
    });
    addTearDown(client.close);
    final api = PerformanceCycleHttpClient(
      HostClient(
        Uri.parse('https://api.example'),
        client,
        allowLoopbackHttp: false,
      ),
    );

    final company = await api.list('token', 'company-a');
    final branch = await api.list(
      'token',
      'company-a',
      branchId: 'af55dfcb-a5e2-4d77-8e93-98a754ca3c89',
    );

    expect(company.canRead, isTrue);
    expect(company.canManage, isFalse);
    expect(company.cycles.single.title, 'Annual review 2026');
    expect(paths[0].path, '/v1/companies/company-a/performance-cycles');
    expect(paths[0].queryParameters, isEmpty);
    expect(paths[1].queryParameters, {
      'branch_id': 'af55dfcb-a5e2-4d77-8e93-98a754ca3c89',
    });
  });

  test('cycle creation uses exact null company scope and operation ID', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return _json({'cycle': {'id': 'c840b1a5-cb71-4f04-9e13-b065899fb147', 'status': 'draft', 'version': 1}}, 201);
    });
    addTearDown(client.close);
    final api = PerformanceCycleHttpClient(
      HostClient(
        Uri.parse('https://api.example'),
        client,
        allowLoopbackHttp: false,
      ),
    );

    await api.create(
      'token',
      'company-a',
      title: 'Annual review 2026',
      periodStart: '2026-01-01',
      periodEnd: '2026-12-31',
      operationId: 'op-create-1',
    );

    expect(seen.method, 'POST');
    expect(seen.url.path, '/v1/companies/company-a/performance-cycles');
    expect(seen.headers['x-operation-id'], 'op-create-1');
    expect(jsonDecode(seen.body), {
      'branch_id': null,
      'title': 'Annual review 2026',
      'period_start': '2026-01-01',
      'period_end': '2026-12-31',
    });
  });

  test('subject assignment pins version and operation id', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return _json({'subject': {'id': 'subject-1', 'assignment_version': 1}, 'cycle_version': 2}, 201);
    });
    addTearDown(client.close);
    final api = PerformanceCycleHttpClient(
      HostClient(
        Uri.parse('https://api.example'),
        client,
        allowLoopbackHttp: false,
      ),
    );

    await api.assignSubject(
      'token',
      'company-a',
      'cycle-1',
      employeeId: 'employee-1',
      reviewerUserIds: const ['user-1', 'user-2'],
      version: 4,
      operationId: 'op-assign-1',
    );

    expect(seen.url.path, '/v1/companies/company-a/performance-cycles/cycle-1/subjects');
    expect(seen.headers['if-match'], '4');
    expect(seen.headers['x-operation-id'], 'op-assign-1');
    expect(jsonDecode(seen.body), {
      'employee_id': 'employee-1',
      'reviewer_user_ids': ['user-1', 'user-2'],
    });
  });

  test('cycle detail parses authorized assignment and event metadata', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return _json({
        'cycle': {
          ..._cycle(),
          'created_by': 'creator-id',
          'created_at': '2026-01-01T00:00:00Z',
        },
        'subjects': [
          {
            'id': 'subject-id',
            'employee_id': 'employee-id',
            'branch_id_at_assignment': null,
            'reviewer_user_ids': ['reviewer-a', 'reviewer-b'],
            'assignment_version': 2,
            'assigned_by': 'manager-id',
            'assigned_at': '2026-01-02T00:00:00Z',
          },
        ],
        'events': [
          {
            'version': 1,
            'action': 'created',
            'subject_id': null,
            'actor_id': 'manager-id',
            'recorded_at': '2026-01-01T00:00:00Z',
          },
        ],
      });
    });
    addTearDown(client.close);
    final api = PerformanceCycleHttpClient(
      HostClient(
        Uri.parse('https://api.example'),
        client,
        allowLoopbackHttp: false,
      ),
    );

    final detail = await api.detail('token', 'company-a', _cycleId);

    expect(seen.method, 'GET');
    expect(
      seen.url.path,
      '/v1/companies/company-a/performance-cycles/$_cycleId',
    );
    expect(seen.url.queryParameters, isEmpty);
    expect(detail.cycle.title, 'Annual review 2026');
    expect(detail.subjects.single.employeeId, 'employee-id');
    expect(detail.subjects.single.reviewerUserIds, ['reviewer-a', 'reviewer-b']);
    expect(detail.subjects.single.assignmentVersion, 2);
    expect(detail.events.single.action, 'created');
    expect(detail.events.single.recordedAt, '2026-01-01T00:00:00Z');
  });

  test('open and close transitions send empty bodies with versions and IDs', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      return _json({'cycle': {'id': _cycleId, 'status': 'open', 'version': 2}});
    });
    addTearDown(client.close);
    final api = PerformanceCycleHttpClient(
      HostClient(
        Uri.parse('https://api.example'),
        client,
        allowLoopbackHttp: false,
      ),
    );

    await api.transition(
      'token',
      'company-a',
      'cycle-id',
      action: 'open',
      version: 4,
      operationId: 'op-open-1',
    );
    await api.transition(
      'token',
      'company-a',
      'cycle-id',
      action: 'close',
      version: 5,
      operationId: 'op-close-1',
    );

    expect(requests, hasLength(2));
    for (var index = 0; index < requests.length; index++) {
      final action = index == 0 ? 'open' : 'close';
      final version = index == 0 ? '4' : '5';
      expect(requests[index].method, 'POST');
      expect(
        requests[index].url.path,
        '/v1/companies/company-a/performance-cycles/cycle-id/$action',
      );
      expect(requests[index].url.queryParameters, isEmpty);
      expect(requests[index].headers['if-match'], version);
      expect(requests[index].headers['x-operation-id'], 'op-$action-1');
      expect(jsonDecode(requests[index].body), isEmpty);
    }
  });

  test('409 and 412 transition responses map to a version conflict', () async {
    for (final (status, action) in [(409, 'open'), (412, 'close')]) {
      final client = MockClient((_) async => _json({'error': 'conflict'}, status));
      addTearDown(client.close);
      final api = PerformanceCycleHttpClient(
        HostClient(
          Uri.parse('https://api.example'),
          client,
          allowLoopbackHttp: false,
        ),
      );

      await expectLater(
        api.transition(
          'token',
          'company-a',
          _cycleId,
          action: action,
          version: 4,
          operationId: 'op-$action-conflict',
        ),
        throwsA(
          isA<HostError>().having(
            (error) => error.reason,
            'reason',
            ApiFailure.conflict,
          ),
        ),
      );
    }
  });
}
