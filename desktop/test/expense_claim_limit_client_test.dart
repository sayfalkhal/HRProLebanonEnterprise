import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/expense_claim_limit_client.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _row() => {
  'id': 'limit-a',
  'branch_id': 'branch-a',
  'category_id': 'category-a',
  'currency': 'USD',
  'job_title_id': null,
  'effective_from': '2026-01-01',
  'effective_to': null,
  'limit_kind': 'maximum',
  'maximum_amount': '100.005',
  'active': true,
  'version': 2,
};

HostClient _host(http.Client client) => HostClient(
  Uri.parse('https://api.example'),
  client,
  allowLoopbackHttp: false,
);

void main() {
  test('loads limits, categories, and currencies under one exact branch', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/expense-claim-limits')) {
        return _json({'limits': [_row()], 'capabilities': {'can_configure': true}});
      }
      if (request.url.path.endsWith('/expense-claim-categories')) {
        return _json({
          'categories': [{
            'id': 'category-a',
            'code': 'TRAVEL',
            'label_ar': 'سفر',
            'label_en': 'Travel',
            'label_fr': 'Voyage',
            'active': true,
          }],
          'capabilities': {'can_configure': true},
        });
      }
      return _json({
        'currencies': [{'currency': 'USD', 'active': true}],
        'capabilities': {'can_configure': true},
      });
    });
    addTearDown(client.close);
    final api = HostExpenseClaimLimitClient(_host(client));

    final result = await api.load(
      'token',
      'company-a',
      branchId: 'branch-a',
    );

    expect(result.canConfigure, isTrue);
    expect(result.limits.single.maximumAmount, '100.005');
    expect(result.categories.single.code, 'TRAVEL');
    expect(result.currencies, ['USD']);
    expect(requests, hasLength(3));
    for (final request in requests) {
      expect(request.url.queryParameters, {'branch_id': 'branch-a'});
    }
  });

  test('POST keeps scope in query and exact body and reuses operation header', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return _json({'limit': _row()}, 201);
    });
    addTearDown(client.close);
    final api = HostExpenseClaimLimitClient(_host(client));

    await api.create(
      'token',
      'company-a',
      branchId: 'branch-a',
      operationId: 'op-create-1',
      fields: {
        'branch_id': 'branch-other',
        'category_id': 'category-a',
        'currency': 'USD',
        'job_title_id': null,
        'effective_from': '2026-01-01',
        'effective_to': null,
        'limit_kind': 'maximum',
        'maximum_amount': '100.005',
        'active': true,
      },
    );

    expect(seen.method, 'POST');
    expect(seen.url.path, '/v1/companies/company-a/expense-claim-limits');
    expect(seen.url.queryParameters, {'branch_id': 'branch-a'});
    expect(seen.headers['x-operation-id'], 'op-create-1');
    expect(jsonDecode(seen.body), {
      'branch_id': 'branch-a',
      'category_id': 'category-a',
      'currency': 'USD',
      'job_title_id': null,
      'effective_from': '2026-01-01',
      'effective_to': null,
      'limit_kind': 'maximum',
      'maximum_amount': '100.005',
      'active': true,
    });
    expect((jsonDecode(seen.body) as Map<String, dynamic>)['branch_id'], 'branch-a');
  });

  test('PATCH pins row version and cannot change target/scope fields', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return _json({'limit': _row()});
    });
    addTearDown(client.close);
    final api = HostExpenseClaimLimitClient(_host(client));

    await api.update(
      'token',
      'company-a',
      ExpenseClaimLimitRecord.fromJson(_row()),
      operationId: 'op-update-1',
      fields: {
        'branch_id': 'branch-other',
        'effective_from': '2026-02-01',
        'effective_to': null,
        'limit_kind': 'unlimited',
        'maximum_amount': null,
        'active': true,
      },
    );

    expect(seen.method, 'PATCH');
    expect(seen.url.path, '/v1/companies/company-a/expense-claim-limits/limit-a');
    expect(seen.url.queryParameters, {'branch_id': 'branch-a'});
    expect(seen.headers['if-match'], '2');
    expect(seen.headers['x-operation-id'], 'op-update-1');
    final body = Map<String, dynamic>.from(jsonDecode(seen.body) as Map);
    expect(body.keys.toSet(), {
      'branch_id',
      'effective_from',
      'effective_to',
      'limit_kind',
      'maximum_amount',
      'active',
    });
    expect(body['branch_id'], 'branch-a');
    expect(body['maximum_amount'], isNull);
  });
}
