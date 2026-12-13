import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_http_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test('detail maps nullable historical project and cost-center references', () async {
    final client = MockClient((_) async => _json({
      'request': {
        'id': 'request-a',
        'employee_id': 'employee-a',
        'branch_id': null,
        'destination': 'Beirut',
        'business_purpose': 'Customer meeting',
        'departure_on': '2032-06-01',
        'return_on': '2032-06-02',
        'project_id': 'project-current',
        'cost_center_id': 'cost-center-current',
        'estimated_amount': '125.50',
        'estimated_currency': 'USD',
        'status': 'approved',
        'version': 5,
        'current_revision': 3,
        'created_at': '2032-01-01T00:00:00Z',
        'updated_at': '2032-01-04T00:00:00Z',
      },
      'approval_steps': <Object>[],
      'events': <Object>[],
      'revisions': [
        {
          'revision': 1,
          'revision_kind': 'submission',
          'branch_id': null,
          'project_id': 'project-revision-one',
          'cost_center_id': 'cost-center-revision-one',
          'destination': 'Beirut',
          'business_purpose': 'Initial trip',
          'departure_on': '2032-06-01',
          'return_on': '2032-06-02',
          'estimated_amount': '100.00',
          'estimated_currency': 'USD',
          'created_at': '2032-01-01T00:00:00Z',
        },
        {
          'revision': 2,
          'revision_kind': 'amendment',
          'branch_id': null,
          'project_id': null,
          'cost_center_id': null,
          'destination': 'Beirut',
          'business_purpose': 'Unassigned current trip',
          'departure_on': '2032-06-01',
          'return_on': '2032-06-03',
          'estimated_amount': '125.50',
          'estimated_currency': 'USD',
          'created_at': '2032-01-02T00:00:00Z',
        },
      ],
      'capabilities': {'can_read': true, 'can_manage': false, 'can_review': false},
    }));
    addTearDown(client.close);
    final travel = HostTravelRequestClient(
      host: HostClient(
        Uri.parse('https://server200:8788'),
        client,
        allowLoopbackHttp: false,
      ),
      token: 'synthetic-session',
      companyId: 'company-a',
    );

    final detail = await travel.detail('request-a');

    expect(detail.revisions[0].projectId, 'project-revision-one');
    expect(detail.revisions[0].costCenterId, 'cost-center-revision-one');
    expect(detail.revisions[1].projectId, isNull);
    expect(detail.revisions[1].costCenterId, isNull);
  });
}
