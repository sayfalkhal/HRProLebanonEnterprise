import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/employee_identity_binding_client.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only client cases. NOT RUN under the current execution gate.

const _companyId = '98100000-0000-4000-a000-000000000001';
const _employeeId = '98100000-0000-4000-a000-000000000002';
const _userId = '98100000-0000-4000-a000-000000000003';
const _bindingId = '98100000-0000-4000-a000-000000000004';
const _token = 'synthetic-session-token';

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

EmployeeIdentityBinding _binding({
  String id = _bindingId,
  String status = 'active',
  int version = 1,
}) => EmployeeIdentityBinding(
  id: id,
  employeeId: _employeeId,
  userId: _userId,
  status: status,
  version: version,
  createdAt: '2026-12-05T16:00:00Z',
  revokedAt: status == 'revoked' ? '2026-12-05T17:00:00Z' : null,
);

void main() {
  test('lists only the frozen binding response fields from the company route', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/v1/companies/$_companyId/identity-bindings');
      expect(request.headers['authorization'], 'Bearer $_token');
      expect(request.body, isEmpty);
      return _json({
        'bindings': [
          {
            'id': _bindingId,
            'employee_id': _employeeId,
            'user_id': _userId,
            'status': 'active',
            'version': 1,
            'created_at': '2026-12-05T16:00:00Z',
            'revoked_at': null,
          },
        ],
      });
    });
    addTearDown(client.close);
    final api = EmployeeIdentityBindingClient(
      HostClient(Uri.parse('https://identity-test.invalid'), client, allowLoopbackHttp: false),
    );

    final bindings = await api.list(_token, _companyId);
    expect(bindings, hasLength(1));
    expect(bindings.single.employeeId, _employeeId);
    expect(bindings.single.userId, _userId);
    expect(bindings.single.status, 'active');
    expect(bindings.single.version, 1);
    expect(bindings.single.toString(), isNot(contains('password')));
  });

  test('bind uses exact body, creation precondition, and operation ID', () async {
    const password = 'SyntheticCurrentPassword!42';
    http.Request? sent;
    final client = MockClient((request) async {
      sent = request;
      return _json({
        'id': _bindingId,
        'employee_id': _employeeId,
        'user_id': _userId,
        'status': 'active',
        'version': 1,
      }, 201);
    });
    addTearDown(client.close);
    final api = EmployeeIdentityBindingClient(
      HostClient(Uri.parse('https://identity-test.invalid'), client, allowLoopbackHttp: false),
    );

    final result = await api.bind(
      token: _token,
      companyId: _companyId,
      employeeId: _employeeId,
      userId: _userId,
      password: password,
      operationId: '98100000-0000-4000-a000-000000000005',
    );

    expect(sent!.method, 'PUT');
    expect(sent!.url.path, '/v1/companies/$_companyId/employees/$_employeeId/identity-binding');
    expect(sent!.headers['if-match'], '1');
    expect(sent!.headers['x-operation-id'], '98100000-0000-4000-a000-000000000005');
    expect(jsonDecode(sent!.body), {'user_id': _userId, 'password': password});
    expect(result.status, 'active');
    expect(result.toString(), isNot(contains(password)));
  });

  test('revoke sends only the current password with the binding version', () async {
    const password = 'SyntheticCurrentPassword!43';
    http.Request? sent;
    final client = MockClient((request) async {
      sent = request;
      return _json({'id': _bindingId, 'status': 'revoked', 'version': 2});
    });
    addTearDown(client.close);
    final api = EmployeeIdentityBindingClient(
      HostClient(Uri.parse('https://identity-test.invalid'), client, allowLoopbackHttp: false),
    );

    await api.revoke(
      token: _token,
      companyId: _companyId,
      binding: _binding(),
      password: password,
      operationId: '98100000-0000-4000-a000-000000000006',
    );

    expect(sent!.method, 'POST');
    expect(sent!.url.path, '/v1/companies/$_companyId/identity-bindings/$_bindingId/revoke');
    expect(sent!.headers['if-match'], '1');
    expect(sent!.headers['x-operation-id'], '98100000-0000-4000-a000-000000000006');
    expect(jsonDecode(sent!.body), {'password': password});
  });

  test('reauthentication failure is typed and does not echo password or server text', () async {
    const password = 'SyntheticCurrentPassword!44';
    final client = MockClient((request) async => _json({
      'error': 'reauthentication_required',
      'message': 'DO_NOT_ECHO_SERVER_OR_PASSWORD',
    }, 401));
    addTearDown(client.close);
    final api = EmployeeIdentityBindingClient(
      HostClient(Uri.parse('https://identity-test.invalid'), client, allowLoopbackHttp: false),
    );

    try {
      await api.bind(
        token: _token,
        companyId: _companyId,
        employeeId: _employeeId,
        userId: _userId,
        password: password,
        operationId: '98100000-0000-4000-a000-000000000007',
      );
      fail('Expected reauthentication failure.');
    } on IdentityBindingError catch (error) {
      expect(error.reason, IdentityBindingFailure.reauthenticationRequired);
      expect(error.toString(), isNot(contains(password)));
      expect(error.toString(), isNot(contains('DO_NOT_ECHO_SERVER_OR_PASSWORD')));
    }
  });
}
