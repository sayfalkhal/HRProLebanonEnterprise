import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:hrpro_desktop/data/host_client.dart';

void main() {
  test('payroll history requests the requested offset and page size', () async {
    final requests = <Uri>[];
    final httpClient = MockClient((request) async {
      requests.add(request.url);
      return http.Response(
        jsonEncode({
          'periods': [
            {
              'id': 'period-${request.url.queryParameters['offset']}',
              'name': 'Payroll history period',
              'frequency': 'monthly',
              'starts_on': '2026-12-01',
              'ends_on': '2026-12-31',
              'salary_proration_basis': null,
              'created_at': '2026-12-01T00:00:00Z',
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final client = HostClient(
      Uri.parse('https://hr.example'),
      httpClient,
      allowLoopbackHttp: false,
    );
    addTearDown(httpClient.close);

    final first = await client.companyPayrollPeriods(
      'session-token',
      'company-id',
      limit: 50,
    );
    final older = await client.companyPayrollPeriods(
      'session-token',
      'company-id',
      offset: 50,
      limit: 50,
    );

    expect(requests, hasLength(2));
    expect(requests[0].queryParameters, {'offset': '0', 'limit': '50'});
    expect(requests[1].queryParameters, {'offset': '50', 'limit': '50'});
    expect(first.single['id'], 'period-0');
    expect(older.single['id'], 'period-50');
  });
}
