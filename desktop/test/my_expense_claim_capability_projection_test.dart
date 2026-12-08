import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test('self-service claim list projects only known boolean capabilities', () {
    final result = MyExpenseClaimsResult.fromJson({
      'claims': [],
      'employee_version': 12,
      'capabilities': {
        'can_read': true,
        'can_create_draft': false,
        'can_submit': true,
        'can_review': 'not-a-boolean',
        'private_reviewer_ids': ['reviewer-secret-id'],
      },
    });

    expect(result.capabilities, {
      'can_read': true,
      'can_create_draft': false,
      'can_submit': true,
    });
  });

  test('self-service claim detail projects only known boolean capabilities', () async {
    final client = MockClient((request) async {
      expect(request.url.path,
          '/v1/companies/company-a/my-expense-claims/claim-a');
      return _json({
        'claim': {'id': 'claim-a', 'status': 'draft', 'version': 3},
        'revisions': [],
        'history': [],
        'review_cycles': [],
        'capabilities': {
          'can_read': true,
          'can_submit': false,
          'can_correct': true,
          'can_review': 'reviewer-secret-id',
          'private_review_scope': {'reviewer_id': 'reviewer-secret-id'},
        },
      });
    });
    addTearDown(client.close);
    final host = HostClient(
      Uri.parse('https://server200:8788'),
      client,
      allowLoopbackHttp: false,
    );

    final detail = await host.myExpenseClaimDetail(
      'synthetic-session',
      'company-a',
      'claim-a',
    );

    expect(detail['capabilities'], {
      'can_read': true,
      'can_submit': false,
      'can_correct': true,
    });
  });
}
