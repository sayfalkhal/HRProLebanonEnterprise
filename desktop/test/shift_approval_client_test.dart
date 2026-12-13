import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/shift_approval_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

ShiftApprovalClient _client(http.Client client) => ShiftApprovalClient(
  HostClient(Uri.parse('https://api.example'), client, allowLoopbackHttp: false),
);

void main() {
  test('loads exact schedule policy and reviewer scopes without travel routes', () async {
    final paths = <Uri>[];
    final client = MockClient((request) async {
      paths.add(request.url);
      if (request.url.path.endsWith('/eligible-reviewers')) {
        return _json({'reviewers': [{'user_id': 'reviewer-a', 'display_name': 'Reviewer A'}]});
      }
      return _json({'policies': [
        {
          'id': 'policy-a',
          'branch_id': null,
          'version': 2,
          'active': true,
          'stages': [{'step': 1, 'reviewer_user_id': 'reviewer-a'}],
        },
      ]});
    });
    addTearDown(client.close);

    final api = _client(client);
    final policies = await api.policies('token', 'company-a');
    final reviewers = await api.eligibleReviewers(
      'token', 'company-a', branchId: null,
    );

    expect(paths[0].path, '/v1/companies/company-a/shift-approval-policies');
    expect(paths[0].queryParameters, isEmpty);
    expect(paths[1].path, '/v1/companies/company-a/shift-approval-policies/eligible-reviewers');
    expect(paths[1].queryParameters, {'branch_id': 'company'});
    expect(policies.single.branchId, isNull);
    expect(policies.single.stages.single.reviewerUserId, 'reviewer-a');
    expect(reviewers.single.displayName, 'Reviewer A');
  });

  test('creates and updates ordered exact-scope policies with versions and operation IDs', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      return _json({'policy': {
        'id': 'policy-a',
        'branch_id': 'branch-a',
        'version': requests.length,
        'active': true,
        'stages': [
          {'step': 1, 'reviewer_user_id': 'reviewer-a'},
          {'step': 2, 'reviewer_user_id': 'reviewer-b'},
        ],
      }}, request.method == 'POST' ? 201 : 200);
    });
    addTearDown(client.close);
    final api = _client(client);

    await api.createPolicy(
      'token', 'company-a', branchId: 'branch-a',
      reviewerUserIds: ['reviewer-a', 'reviewer-b'], operationId: 'op-create',
    );
    await api.updatePolicy(
      'token', 'company-a',
      const ShiftApprovalPolicy(
        id: 'policy-a', branchId: 'branch-a', version: 1, active: true,
        stages: [ShiftApprovalStage(step: 1, reviewerUserId: 'reviewer-a')],
      ),
      reviewerUserIds: ['reviewer-b', 'reviewer-a'], active: false,
      operationId: 'op-update',
    );

    expect(requests[0].url.path, '/v1/companies/company-a/shift-approval-policies');
    expect(requests[0].headers['x-operation-id'], 'op-create');
    expect(jsonDecode(requests[0].body), {
      'branch_id': 'branch-a',
      'stages': [
        {'reviewer_user_id': 'reviewer-a'},
        {'reviewer_user_id': 'reviewer-b'},
      ],
    });
    expect(requests[1].method, 'PUT');
    expect(requests[1].url.path, '/v1/companies/company-a/shift-approval-policies/policy-a');
    expect(requests[1].headers['if-match'], '1');
    expect(requests[1].headers['x-operation-id'], 'op-update');
    expect(jsonDecode(requests[1].body), {
      'active': false,
      'stages': [
        {'reviewer_user_id': 'reviewer-b'},
        {'reviewer_user_id': 'reviewer-a'},
      ],
    });
  });

  test('reviews only queue DTO and decision carries version, reason and operation ID', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/review-queue')) {
        return _json({'requests': [
          {
            'id': 'request-a',
            'kind': 'self_change',
            'effective_on': '2026-12-15',
            'status': 'review',
            'version': 7,
            'requester_employee_no': 'E-17',
            'branch_ids': [null, 'branch-a'],
            'approval_step': 2,
            'approval_steps': 3,
            'policy_versions': [{'branch_id': 'branch-a', 'version': 4}],
            'change': {'override_kind': 'rest', 'reason': 'Requested adjustment'},
          },
        ]});
      }
      return _json({'request': {'id': 'request-a', 'status': 'rejected', 'version': 8}});
    });
    addTearDown(client.close);
    final api = _client(client);
    final request = (await api.reviewQueue('token', 'company-a')).single;
    await api.decide(
      'token', 'company-a', request, approve: false,
      reason: 'Insufficient coverage', operationId: 'op-reject',
    );
    await api.decide(
      'token', 'company-a', request, approve: true,
      operationId: 'op-approve',
    );

    expect(requests[0].url.path, '/v1/companies/company-a/shift-requests/review-queue');
    expect(request.approvalStep, 2);
    expect(request.approvalSteps, 3);
    expect(request.branchIds, [null, 'branch-a']);
    expect(request.policyVersions.single.version, 4);
    expect(request.change?['reason'], 'Requested adjustment');
    expect(requests[1].url.path, '/v1/companies/company-a/shift-requests/request-a/approval-decision');
    expect(requests[1].headers['if-match'], '7');
    expect(requests[1].headers['x-operation-id'], 'op-reject');
    expect(jsonDecode(requests[1].body), {
      'decision': 'rejected',
      'reason': 'Insufficient coverage',
    });
    expect(requests[2].headers['if-match'], '7');
    expect(requests[2].headers['x-operation-id'], 'op-approve');
    expect(jsonDecode(requests[2].body), {'decision': 'approved'});
  });
}
