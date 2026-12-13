import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/f44_goal_client.dart';
import 'package:hrpro_desktop/data/f44_goal_http_client.dart';
import 'package:hrpro_desktop/data/f44_goal_reference_source.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _scope = F44GoalScope(
  type: F44GoalScopeType.employee,
  id: 'employee-a',
  label: 'Employee A',
);

const _branchScope = F44GoalScope(
  type: F44GoalScopeType.branch,
  id: 'branch-b',
  label: 'Branch B',
);

class _References implements F44GoalReferenceSource {
  @override
  Future<List<F44GoalScope>> scopes() async => const [_scope];

  @override
  Future<F44GoalChoices> choices(
    F44GoalScopeType scopeType, {
    String? targetId,
  }) async => const F44GoalChoices(targets: [], people: []);

  @override
  Future<Map<String, String>> employeeLabels() async => const {
    'owner-a': 'Owner A',
  };
}

class _UnavailableReferences implements F44GoalReferenceSource {
  @override
  Future<List<F44GoalScope>> scopes() async =>
      throw const HostError(ApiFailure.forbidden);

  @override
  Future<F44GoalChoices> choices(
    F44GoalScopeType scopeType, {
    String? targetId,
  }) async =>
      throw const HostError(ApiFailure.forbidden);

  @override
  Future<Map<String, String>> employeeLabels() async =>
      throw const HostError(ApiFailure.forbidden);
}

void main() {
  test('company scope is sent as an explicit scope kind without target ID', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return _json({
        'goals': [],
        'capabilities': {'can_read': true, 'can_manage': true},
      });
    });
    addTearDown(client.close);
    final goals = HostF44GoalClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
      references: _UnavailableReferences(),
    );
    await goals.list(const F44GoalListFilter(
      scope: F44GoalScope(type: F44GoalScopeType.company, id: null, label: 'Company'),
    ));

    expect(captured.url.queryParameters, {
      'scope_kind': 'company',
      'limit': '100',
      'offset': '0',
    });
    expect(captured.url.queryParameters.keys, isNot(contains('employee_id')));
    expect(captured.url.queryParameters.keys, isNot(contains('team_id')));
    expect(captured.url.queryParameters.keys, isNot(contains('branch_id')));
  });

  test('a target scope without its required target ID sends no capability query', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return _json({'goals': [], 'capabilities': {'can_read': true, 'can_manage': true}});
    });
    addTearDown(client.close);
    final goals = HostF44GoalClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
      references: _UnavailableReferences(),
    );

    await expectLater(
      goals.list(const F44GoalListFilter(
        scope: F44GoalScope(type: F44GoalScopeType.branch, id: null, label: 'Branch'),
      )),
      throwsA(isA<FormatException>()),
    );
    expect(requests, 0);
  });

  test('an explicit team tuple remains blocked pending the owner decision', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return _json({'goals': [], 'capabilities': {'can_read': true, 'can_manage': true}});
    });
    addTearDown(client.close);
    final goals = HostF44GoalClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
      references: _UnavailableReferences(),
    );

    await expectLater(
      goals.list(const F44GoalListFilter(
        scope: F44GoalScope(type: F44GoalScopeType.team, id: 'team-c', label: 'Team C'),
      )),
      throwsA(isA<FormatException>()),
    );
    expect(requests, 0);
  });

  test('exact branch goal list uses server capabilities without company directory access', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return _json({
        'goals': [],
        'capabilities': {'can_read': true, 'can_manage': true},
      });
    });
    addTearDown(client.close);
    final goals = HostF44GoalClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
      references: _UnavailableReferences(),
    );
    final page = await goals.list(const F44GoalListFilter(scope: _branchScope));

    expect(captured.method, 'GET');
    expect(captured.url.queryParameters, {
      'scope_kind': 'branch',
      'branch_id': 'branch-b',
      'limit': '100',
      'offset': '0',
    });
    expect(page.canRead, isTrue);
    expect(page.canManage, isTrue);
    expect(page.goals, isEmpty);
    expect(page.scopes, contains(_branchScope));
  });

  test('collection filter is one exact scope and preserves scalar revision', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return _json({
        'goals': [
          {
            'id': 'goal-a',
            'scope_kind': 'employee',
            'scope_id': 'employee-a',
            'owner_employee_id': 'owner-a',
            'status': 'assigned',
            'version': 4,
            'current_revision': 2,
            'period_start': '2026-01-01',
            'period_end': '2026-12-31',
            'title': 'Reduce response time',
            'unit': 'minutes',
            'direction': 'lower_is_better',
          },
        ],
        'capabilities': {'can_read': true, 'can_manage': true},
      });
    });
    addTearDown(client.close);
    final goals = HostF44GoalClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
      references: _References(),
    );
    final page = await goals.list(const F44GoalListFilter(scope: _scope));
    expect(captured.method, 'GET');
    expect(captured.url.path, '/v1/companies/company-a/goals');
    expect(captured.url.queryParameters, {
      'scope_kind': 'employee',
      'employee_id': 'employee-a',
      'limit': '100',
      'offset': '0',
    });
    expect(page.canManage, isTrue);
    expect(page.goals.single.currentRevisionVersion, 2);
    expect(page.goals.single.ownerLabel, 'Owner A');
  });

  test('create uses exact scoped body and operation header', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return _json({
        'goal': {'id': 'goal-a', 'status': 'draft', 'version': 1},
      }, 201);
    });
    addTearDown(client.close);
    final goals = HostF44GoalClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
      references: _References(),
    );
    final created = await goals.create(
      const F44GoalRevisionInput(
        scope: _scope,
        ownerEmployeeId: 'employee-a',
        participantEmployeeIds: ['participant-a'],
        title: 'Reduce response time',
        description: 'Service target',
        periodStart: '2026-01-01',
        periodEnd: '2026-12-31',
        effectiveFrom: '2026-01-01',
        baseline: '20',
        target: '12',
        unit: 'minutes',
        direction: 'lower_is_better',
        weight: '25.5',
      ),
      operationId: 'operation-a',
    );
    expect(captured.method, 'POST');
    expect(captured.url.path, '/v1/companies/company-a/goals');
    expect(captured.headers['x-operation-id'], 'operation-a');
    expect(jsonDecode(captured.body), {
      'scope_kind': 'employee',
      'employee_id': 'employee-a',
      'owner_employee_id': 'employee-a',
      'participant_employee_ids': ['participant-a'],
      'title': 'Reduce response time',
      'description': 'Service target',
      'period_start': '2026-01-01',
      'period_end': '2026-12-31',
      'effective_from': '2026-01-01',
      'baseline': '20',
      'target': '12',
      'unit': 'minutes',
      'direction': 'lower_is_better',
      'weight_percent': '25.5',
    });
    expect(created.status, 'draft');
  });

  test('revision PATCH sends revision fields only with version and operation', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return _json({
        'goal': {'id': 'goal-a', 'status': 'assigned', 'version': 5},
      });
    });
    addTearDown(client.close);
    final goals = HostF44GoalClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
      references: _References(),
    );
    await goals.revise(
      'goal-a',
      const F44GoalRevisionInput(
        scope: _scope,
        ownerEmployeeId: 'employee-a',
        participantEmployeeIds: ['participant-a'],
        title: 'Reduce response time',
        periodStart: '2026-01-01',
        periodEnd: '2026-12-31',
        effectiveFrom: '2026-06-01',
        baseline: '20',
        target: '12',
        unit: 'minutes',
        direction: 'lower_is_better',
      ),
      version: 4,
      operationId: 'revision-operation',
    );
    expect(captured.method, 'PATCH');
    expect(captured.url.path, '/v1/companies/company-a/goals/goal-a');
    expect(captured.headers['if-match'], '4');
    expect(captured.headers['x-operation-id'], 'revision-operation');
    expect(jsonDecode(captured.body), {
      'owner_employee_id': 'employee-a',
      'participant_employee_ids': ['participant-a'],
      'title': 'Reduce response time',
      'period_start': '2026-01-01',
      'period_end': '2026-12-31',
      'effective_from': '2026-06-01',
      'baseline': '20',
      'target': '12',
      'unit': 'minutes',
      'direction': 'lower_is_better',
    });
  });

  test('detail and history parse #394 current revision and review metadata', () async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/history')) {
        return _json({
          'history': [
            {
              'kind': 'revision',
              'version': 2,
              'recorded_at': '2026-06-01T00:00:00Z',
              'revision': {'title': 'Revised title'},
            },
            {
              'kind': 'event',
              'version': 6,
              'event_type': 'review_rejected',
              'actor_id': 'reviewer-a',
              'details': {'decision': 'reject'},
              'occurred_at': '2026-08-02T00:00:00Z',
            },
            {
              'kind': 'actual',
              'actual_id': 'actual-a',
              'revision_version': 2,
              'effective_on': '2026-08-01',
              'actual': '15',
              'source': 'manual',
              'submitted_by': 'employee-a',
              'submitted_at': '2026-08-01T00:00:00Z',
              'decision': 'reject',
              'review_note': 'Add evidence',
            },
          ],
        });
      }
      return _json({
        'goal': {
          'id': 'goal-a',
          'scope_kind': 'employee',
          'scope_id': 'employee-a',
          'owner_employee_id': 'owner-a',
          'participant_employee_ids': ['participant-a'],
          'status': 'assigned',
          'version': 6,
          'current_revision': {
            'revision': 2,
            'title': 'Revised title',
            'description': 'Description',
            'period_start': '2026-01-01',
            'period_end': '2026-12-31',
            'effective_from': '2026-06-01',
            'baseline': '20',
            'target': '12',
            'unit': 'minutes',
            'direction': 'lower_is_better',
            'source_kind': 'manual',
            'weight_percent': '25.50',
          },
          'actuals': [
            {
              'actual_id': 'actual-a',
              'revision_version': 2,
              'effective_on': '2026-08-01',
              'actual': '15',
              'source': 'manual',
              'submitted_by': 'employee-a',
              'submitted_at': '2026-08-01T00:00:00Z',
              'decision': 'reject',
              'reviewer_id': 'reviewer-a',
              'reviewed_at': '2026-08-02T00:00:00Z',
              'note': 'Evidence',
              'review_note': 'Add evidence',
            },
          ],
        },
        'capabilities': {'can_submit_actual': true},
      });
    });
    addTearDown(client.close);
    final goals = HostF44GoalClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
      references: _References(),
    );
    final detail = await goals.detail('goal-a');
    expect(detail.currentRevisionVersion, 2);
    expect(detail.weightPercent, '25.50');
    expect(detail.actuals.single.id, 'actual-a');
    expect(detail.actuals.single.reviewedAt, '2026-08-02T00:00:00Z');
    expect(detail.actuals.single.reviewNote, 'Add evidence');
    final history = await goals.history('goal-a');
    expect(history.entries.map((entry) => entry.kind), ['revision', 'event', 'actual']);
    expect(history.entries[1].action, 'review_rejected');
    expect(history.entries[2].version, 2);
    expect(history.entries[2].occurredAt, '2026-08-01T00:00:00Z');
  });

  test('actual submission and review use the version and stable actual ID', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/actuals')) {
        return _json({
          'goal': {'id': 'goal-a', 'status': 'submitted', 'version': 5},
          'actual': {
            'actual_id': 'actual-a',
            'revision_version': 2,
            'effective_on': '2026-08-01',
            'actual': '15',
            'source': 'manual',
          },
        });
      }
      return _json({
        'goal': {'id': 'goal-a', 'status': 'assigned', 'version': 6},
        'review': {
          'actual_id': 'actual-a',
          'decision': 'reject',
          'reviewed_by': 'reviewer-a',
          'reviewed_at': '2026-08-02T00:00:00Z',
        },
      });
    });
    addTearDown(client.close);
    final goals = HostF44GoalClient(
      host: HostClient(Uri.parse('https://server200:8788'), client, allowLoopbackHttp: false),
      token: 'synthetic-session',
      companyId: 'company-a',
      references: _References(),
    );
    final actualReceipt = await goals.recordManualActual(
      'goal-a',
      const F44GoalManualActualInput(
        effectiveOn: '2026-08-01',
        actual: '15',
        revisionVersion: 2,
        sourceReference: 'ticket-1',
        note: 'Evidence',
      ),
      version: 4,
      operationId: 'actual-operation',
    );
    final reviewReceipt = await goals.review(
      'goal-a',
      const F44GoalReviewInput(
        actualId: 'actual-a',
        decision: F44GoalReviewDecision.reject,
        note: 'Not ready',
      ),
      version: 5,
      operationId: 'review-operation',
    );
    expect(requests[0].url.path, '/v1/companies/company-a/goals/goal-a/actuals');
    expect(requests[0].headers['if-match'], '4');
    expect(requests[0].headers['x-operation-id'], 'actual-operation');
    expect(jsonDecode(requests[0].body), {
      'effective_on': '2026-08-01',
      'actual': '15',
      'source': 'manual',
      'revision_version': 2,
      'source_reference': 'ticket-1',
      'note': 'Evidence',
    });
    expect(actualReceipt.actualId, 'actual-a');
    expect(requests[1].url.path, '/v1/companies/company-a/goals/goal-a/review');
    expect(requests[1].headers['if-match'], '5');
    expect(requests[1].headers['x-operation-id'], 'review-operation');
    expect(jsonDecode(requests[1].body), {
      'actual_id': 'actual-a',
      'decision': 'reject',
      'note': 'Not ready',
    });
    expect(reviewReceipt.actualId, 'actual-a');
    expect(reviewReceipt.status, 'assigned');
  });
}
