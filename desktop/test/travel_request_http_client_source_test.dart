import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_http_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _employeeId = '00000000-0000-4000-8000-000000000011';
const _requestId = '00000000-0000-4000-8000-000000000022';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _requestRecord() => {
  'id': _requestId,
  'employee_id': _employeeId,
  'branch_id': null,
  'destination': 'Tripoli',
  'business_purpose': 'Client visit',
  'departure_on': '2026-08-01',
  'return_on': '2026-08-03',
  'project_id': null,
  'cost_center_id': null,
  'estimated_amount': '125.50',
  'estimated_currency': 'USD',
  'status': 'draft',
  'version': 1,
  'current_revision': 1,
  'created_at': '2026-07-01T10:00:00Z',
  'updated_at': '2026-07-01T10:00:00Z',
};

void main() {
  test('employee list sends exactly employee_id and preserves estimate strings', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return _json({
        'requests': [_requestRecord()],
        'capabilities': {
          'can_read': true,
          'can_manage': true,
          'can_review': false,
        },
      });
    });
    addTearDown(client.close);
    final travel = HostTravelRequestClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
    );
    final result = await travel.requestsForEmployee(_employeeId);
    expect(captured.method, 'GET');
    expect(captured.url.path, '/v1/companies/company-a/travel/requests');
    expect(captured.url.queryParameters, {'employee_id': _employeeId});
    expect(result.requests.single.estimatedAmount, '125.50');
    expect(result.requests.single.estimatedCurrency, 'USD');
    expect(result.requests.single.currentRevision, 1);
  });

  test('detail binds approved request, approval steps and safe event fields', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return _json({
        'request': _requestRecord(),
        'approval_steps': [
          {
            'revision': 1,
            'step_number': 1,
            'reviewer_user_id': 'private-reviewer-id',
            'decision': 'approved',
            'reason': null,
            'actor_id': 'private-actor-id',
            'decided_at': '2026-07-02T10:00:00Z',
          },
        ],
        'events': [
          {
            'version': 1,
            'event': 'request_created',
            'actor_id': 'private-actor-id',
            'details': {'estimated_amount': '125.50'},
            'occurred_at': '2026-07-01T10:00:00Z',
          },
        ],
        'revisions': [
          {
            'revision': 1,
            'revision_kind': 'submission',
            'branch_id': 'private-branch-id',
            'destination': 'Tripoli',
            'business_purpose': 'Client visit',
            'departure_on': '2026-08-01',
            'return_on': '2026-08-03',
            'project_id': null,
            'cost_center_id': null,
            'estimated_amount': '000125.5000',
            'estimated_currency': 'USD',
            'approval_policy_id': 'private-policy-id',
            'approval_policy_version': 3,
            'submitted_by': 'private-submitter-id',
            'created_by': 'private-creator-id',
            'created_at': '2026-07-01T10:00:00Z',
            'actual_amount': '999999.99',
            'actual_currency': 'XXX',
            'expense_claim_id': 'private-claim-id',
            'payment_id': 'private-payment-id',
          },
        ],
        'capabilities': {'can_read': true, 'can_manage': false, 'can_review': false},
      });
    });
    addTearDown(client.close);
    final travel = HostTravelRequestClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
    );
    final detail = await travel.detail(_requestId);
    expect(captured.url.path, '/v1/companies/company-a/travel/requests/$_requestId');
    expect(captured.url.hasQuery, isFalse);
    expect(detail.request.estimatedAmount, '125.50');
    expect(detail.approvalSteps.single.decision, 'approved');
    expect(detail.events.single.event, 'request_created');
    expect(detail.capabilities.canRead, isTrue);
    expect(detail.revisions.single.revision, 1);
    expect(detail.revisions.single.revisionKind, 'submission');
    expect(detail.revisions.single.estimatedAmount, '000125.5000');
    expect(detail.revisions.single.estimatedCurrency, 'USD');
    expect(detail.revisions.single.destination, 'Tripoli');
  });

  test('subject choices need both sensitive employee and managed branch scope', () async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/employees')) {
        return _json({
          'employees': [
            {
              'id': _employeeId,
              'employee_no': 'EMP-011',
              'status': 'active',
              'hire_date': '2020-01-01',
              'version': 1,
              'branch_id': 'branch-a',
              'can_read_sensitive': true,
            },
            {
              'id': '00000000-0000-4000-8000-000000000012',
              'employee_no': 'EMP-012',
              'status': 'active',
              'hire_date': '2020-01-01',
              'version': 1,
              'branch_id': 'branch-b',
              'can_read_sensitive': true,
            },
          ],
          'branches': [],
          'organization_units': [],
          'can_read_sensitive': false,
        });
      }
      return _json({
        'branches': [{'id': 'branch-a'}],
        'capabilities': {'can_manage_company': false, 'can_manage_branch': true},
      });
    });
    addTearDown(client.close);
    final travel = HostTravelRequestClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
    );
    final subjects = await travel.availableSubjects();
    expect(subjects.map((subject) => subject.employeeNo), ['EMP-011']);
  });
}
