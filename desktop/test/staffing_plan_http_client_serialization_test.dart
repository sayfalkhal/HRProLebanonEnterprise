import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/staffing_plan_client.dart';
import 'package:hrpro_desktop/data/staffing_plan_http_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _jsonResponse(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _detailBody() => {
  'staffing_plan': {
    'id': 'plan-synthetic-1',
    'company_id': 'company-synthetic-1',
    'period_start': '2032-01-01',
    'period_end': '2032-12-31',
    'status': 'draft',
    'version': 5,
    'created_at': '2031-12-01T00:00:00Z',
    'updated_at': '2031-12-02T00:00:00Z',
    'line_count': 1,
    'planned_headcount': 2147483647,
    'lines': [
      {
        'id': 'line-synthetic-1',
        'department_id': 'department-synthetic-1',
        'job_title_id': null,
        'planned_headcount': 2147483647,
        'budget_amount': '9999999999999999.9999',
        'budget_currency': 'USD',
        'need_note': null,
        'version': 1,
        'can_manage': true,
        'created_at': '2031-12-02T00:00:00Z',
        'updated_at': '2031-12-02T00:00:00Z',
      },
    ],
    'summary': {
      'planned_headcount': 2147483647,
      'budgets_by_currency': [
        {'currency': 'USD', 'amount': '9999999999999999.9999'},
      ],
    },
  },
  'capabilities': {
    'can_edit_plan': false,
    'can_archive': false,
    'can_create_line': true,
  },
};

StaffingPlanLineInput _input(int headcount) => StaffingPlanLineInput(
  departmentId: 'department-synthetic-1',
  plannedHeadcount: headcount,
  budgetAmount: '9999999999999999.9999',
  budgetCurrency: 'USD',
  needNote: null,
);

void main() {
  test('serializes int4 maximum and exact decimal text without rounding', () async {
    final bodies = <Map<String, dynamic>>[];
    final transport = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path.endsWith('/plan-synthetic-1/lines')) {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _jsonResponse({});
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/plan-synthetic-1')) {
        return _jsonResponse(_detailBody());
      }
      return http.Response('{}', 404);
    });
    addTearDown(transport.close);
    final api = HostStaffingPlanClient(
      HostClient(
        Uri.parse('https://server200:8788'),
        transport,
        allowLoopbackHttp: false,
      ),
    );

    final detail = await api.createLine(
      token: 'synthetic-session',
      companyId: 'company-synthetic-1',
      planId: 'plan-synthetic-1',
      expectedPlanVersion: 4,
      operationId: '123e4567-e89b-42d3-a456-426614174000',
      input: _input(2147483647),
    );

    expect(detail.plan.plannedHeadcount, 2147483647);
    expect(bodies, hasLength(1));
    expect(bodies.single['planned_headcount'], 2147483647);
    expect(bodies.single['budget_amount'], '9999999999999999.9999');
    expect(bodies.single['budget_currency'], 'USD');
  });

  test('rejects values outside int4 before sending a request', () async {
    final requests = <http.Request>[];
    final transport = MockClient((request) async {
      requests.add(request);
      return _jsonResponse({});
    });
    addTearDown(transport.close);
    final api = HostStaffingPlanClient(
      HostClient(
        Uri.parse('https://server200:8788'),
        transport,
        allowLoopbackHttp: false,
      ),
    );

    for (final value in [-1, 2147483648]) {
      await expectLater(
        api.createLine(
          token: 'synthetic-session',
          companyId: 'company-synthetic-1',
          planId: 'plan-synthetic-1',
          expectedPlanVersion: 4,
          operationId: '123e4567-e89b-42d3-a456-426614174001',
          input: _input(value),
        ),
        throwsA(isA<ArgumentError>()),
      );
    }

    expect(requests, isEmpty);
  });
}
