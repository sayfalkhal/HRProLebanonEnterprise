import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/shift_request_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _request = MyShiftRequestRecord(
  id: 'a76e9762-b0eb-4852-b896-54e3a1a968bb',
  kind: 'swap',
  effectiveOn: '2026-12-15',
  status: 'pending',
  version: 4,
  createdAt: '2026-12-05T10:00:00Z',
  updatedAt: '2026-12-05T10:00:00Z',
);

const _invitation = ShiftSwapInvitationRecord(
  id: 'b36f4766-995a-46f0-a48e-e49f65b3a7b8',
  effectiveOn: '2026-12-15',
  requesterEmployeeNo: 'E-104',
  status: 'pending',
  version: 6,
  createdAt: '2026-12-05T10:00:00Z',
);

HostShiftRequestClient _client(http.Client httpClient) => HostShiftRequestClient(
  HostClient(Uri.parse('https://api.example'), httpClient, allowLoopbackHttp: false),
);

void main() {
  test('loads only the authenticated employee request and invitation routes', () async {
    final paths = <Uri>[];
    final client = MockClient((request) async {
      paths.add(request.url);
      if (request.url.path.endsWith('/my-shift-requests')) {
        return _json({
          'requests': [
            {
              'id': _request.id,
              'kind': 'self_change',
              'effective_on': '2026-12-15',
              'status': 'pending',
              'version': 1,
              'created_at': '2026-12-05T10:00:00Z',
              'updated_at': '2026-12-05T10:00:00Z',
              'change': {'override_kind': 'rest', 'reason': 'Personal request'},
            },
          ],
        });
      }
      return _json({
        'invitations': [
          {
            'id': _invitation.id,
            'effective_on': _invitation.effectiveOn,
            'requester_employee_no': _invitation.requesterEmployeeNo,
            'status': _invitation.status,
            'version': _invitation.version,
            'created_at': _invitation.createdAt,
          },
        ],
      });
    });
    addTearDown(client.close);

    final snapshot = await _client(client).load('token', 'company-a');

    expect(paths.map((uri) => uri.path), [
      '/v1/companies/company-a/my-shift-requests',
      '/v1/companies/company-a/shift-swap-invitations',
    ]);
    expect(paths.every((uri) => uri.queryParameters.isEmpty), isTrue);
    expect(snapshot.requests.single.change?['override_kind'], 'rest');
    expect(snapshot.invitations.single.requesterEmployeeNo, 'E-104');
  });

  test('self change derives requester and branch; body omits identity fields and weekday', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return _json({'request': {'id': 'request-id', 'status': 'pending', 'version': 1}}, 201);
    });
    addTearDown(client.close);

    await _client(client).createSelfChange(
      'token',
      'company-a',
      effectiveOn: '2026-12-15',
      operationId: 'op-self-1',
      change: {
        'override_kind': 'work',
        'reason': 'Requested adjustment',
        'schedule': {
          'name': 'Proposed shift',
          'type': 'fixed',
          'start_time': '08:00',
          'end_time': '16:00',
          'ends_next_day': false,
        },
      },
    );

    expect(seen.method, 'POST');
    expect(seen.url.path, '/v1/companies/company-a/shift-requests');
    expect(seen.url.queryParameters, isEmpty);
    expect(seen.headers['x-operation-id'], 'op-self-1');
    final body = Map<String, dynamic>.from(jsonDecode(seen.body) as Map);
    expect(body, {
      'kind': 'self_change',
      'effective_on': '2026-12-15',
      'change': {
        'override_kind': 'work',
        'reason': 'Requested adjustment',
        'schedule': {
          'name': 'Proposed shift',
          'type': 'fixed',
          'start_time': '08:00',
          'end_time': '16:00',
          'ends_next_day': false,
        },
      },
    });
    expect(body.keys, isNot(contains('employee_id')));
    expect(body.keys, isNot(contains('branch_id')));
    expect((body['change'] as Map)['schedule'], isNot(contains('weekdays')));
  });

  test('swap creation sends only the approved peer and date fields', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return _json({'request': {'id': 'request-id', 'status': 'pending', 'version': 1}}, 201);
    });
    addTearDown(client.close);

    await _client(client).createSwap(
      'token',
      'company-a',
      effectiveOn: '2026-12-15',
      peerEmployeeId: '123e4567-e89b-42d3-a456-426614174000',
      operationId: 'op-swap-1',
    );

    expect(seen.url.path, '/v1/companies/company-a/shift-requests');
    expect(seen.headers['x-operation-id'], 'op-swap-1');
    expect(jsonDecode(seen.body), {
      'kind': 'swap',
      'effective_on': '2026-12-15',
      'peer_employee_id': '123e4567-e89b-42d3-a456-426614174000',
    });
  });

  test('peer decisions and requester withdrawal pin version and operation ID', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      return _json({'request': {'id': 'request-id', 'status': 'peer_accepted', 'version': 7}});
    });
    addTearDown(client.close);
    final api = _client(client);

    await api.respondToInvitation(
      'token',
      'company-a',
      _invitation,
      accept: true,
      operationId: 'op-peer-accept',
    );
    await api.respondToInvitation(
      'token',
      'company-a',
      _invitation,
      accept: false,
      reason: 'Cannot work that day',
      operationId: 'op-peer-reject',
    );
    await api.withdraw(
      'token',
      'company-a',
      _request,
      operationId: 'op-withdraw',
    );

    expect(requests, hasLength(3));
    expect(requests[0].url.path, '/v1/companies/company-a/shift-requests/${_invitation.id}/peer-response');
    expect(requests[0].headers['if-match'], '${_invitation.version}');
    expect(requests[0].headers['x-operation-id'], 'op-peer-accept');
    expect(jsonDecode(requests[0].body), {'decision': 'accepted'});
    expect(requests[1].headers['if-match'], '${_invitation.version}');
    expect(requests[1].headers['x-operation-id'], 'op-peer-reject');
    expect(jsonDecode(requests[1].body), {
      'decision': 'rejected',
      'reason': 'Cannot work that day',
    });
    expect(requests[2].url.path, '/v1/companies/company-a/my-shift-requests/${_request.id}/withdraw');
    expect(requests[2].headers['if-match'], '${_request.version}');
    expect(requests[2].headers['x-operation-id'], 'op-withdraw');
    expect(jsonDecode(requests[2].body), isEmpty);
  });
}
