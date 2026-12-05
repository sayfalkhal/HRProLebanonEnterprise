import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/performance_cycle_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _cycle() => {
  'id': 'c840b1a5-cb71-4f04-9e13-b065899fb147',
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
}
