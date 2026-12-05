import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'f44_goal_client.dart';
import 'f44_goal_reference_source.dart';
import 'host_client.dart';

/// HTTP binding for the W1 F44 v1 routes. Reference choices still come from
/// the existing authorized directory sources.
class HostF44GoalClient implements F44GoalClient {
  const HostF44GoalClient({
    required this.host,
    required this.token,
    required this.companyId,
    required this.references,
  });

  final HostClient host;
  final String token;
  final String companyId;
  final F44GoalReferenceSource references;

  String get _collection => '/v1/companies/$companyId/goals';

  @override
  Future<List<F44GoalScope>> availableScopes() => references.scopes();

  @override
  Future<F44GoalChoices> choices(
    F44GoalScopeType scopeType, {
    String? targetId,
  }) => references.choices(scopeType, targetId: targetId);

  @override
  Future<F44GoalListResult> list(F44GoalListFilter filter) async {
    final scope = filter.scope;
    final query = <String, String>{
      ..._scopeQuery(scope),
      if (filter.periodStart != null) 'period_start': filter.periodStart!,
      if (filter.periodEnd != null) 'period_end': filter.periodEnd!,
      'limit': '100',
      'offset': '0',
    };
    final body = await _request('GET', _collection, query: query);
    final capabilities = Map<String, dynamic>.from(body['capabilities'] as Map);
    final rows = (body['goals'] as List)
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList(growable: false);
    // The goals API is the authority for scope read/manage. Optional directory
    // enrichment must not prevent a branch-scoped reader from seeing rows that
    // the server already returned under RLS.
    final scopes = await _bestEffortScopes();
    final labels = await _bestEffortEmployeeLabels();
    final goals = rows
        .map((value) => _listRecord(
              value,
              scopes: scopes,
              employeeLabels: labels,
            ))
        .toList();
    final visibleScopes = <F44GoalScope>[
      ...scopes,
      for (final goal in goals)
        if (!scopes.any((scope) => scope == goal.scope)) goal.scope,
      if (scope != null && !scopes.any((item) => item == scope) &&
          !goals.any((goal) => goal.scope == scope))
        scope,
    ];
    return F44GoalListResult(
      goals: goals,
      canRead: capabilities['can_read'] == true,
      canManage: capabilities['can_manage'] == true,
      scopes: visibleScopes,
    );
  }

  @override
  Future<F44GoalMutationResult> create(
    F44GoalRevisionInput input, {
    required String operationId,
  }) async {
    final body = await _request(
      'POST',
      _collection,
      headers: {'x-operation-id': operationId},
      body: _revisionBody(input),
    );
    return _mutationResult(body, actualId: _actualId(body));
  }

  @override
  Future<F44GoalRecord> detail(String goalId) async {
    final body = await _request('GET', '$_collection/$goalId');
    final scopes = await _bestEffortScopes();
    final employeeLabels = await _bestEffortEmployeeLabels();
    return _detailRecord(
      Map<String, dynamic>.from(body['goal'] as Map),
      capabilities: Map<String, dynamic>.from(body['capabilities'] as Map),
      scopes: scopes,
      employeeLabels: employeeLabels,
    );
  }

  Future<List<F44GoalScope>> _bestEffortScopes() async {
    try {
      return await references.scopes();
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, String>> _bestEffortEmployeeLabels() async {
    try {
      return await references.employeeLabels();
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<F44GoalHistory> history(String goalId) async {
    final body = await _request('GET', '$_collection/$goalId/history');
    return F44GoalHistory(
      entries: (body['history'] as List)
          .map((row) => _historyEntry(Map<String, dynamic>.from(row as Map)))
          .toList(),
    );
  }

  @override
  Future<F44GoalMutationResult> revise(
    String goalId,
    F44GoalRevisionInput input, {
    required int version,
    required String operationId,
  }) async {
    final body = await _request(
      'PATCH',
      '$_collection/$goalId',
      headers: {
        'if-match': '$version',
        'x-operation-id': operationId,
      },
      body: _revisionPatchBody(input),
    );
    return _mutationResult(body, actualId: _actualId(body));
  }

  @override
  Future<F44GoalMutationResult> assign(
    String goalId, {
    required int version,
    required String operationId,
  }) async {
    final body = await _request(
      'POST',
      '$_collection/$goalId/assign',
      headers: {
        'if-match': '$version',
        'x-operation-id': operationId,
      },
    );
    return _mutationResult(body);
  }

  @override
  Future<F44GoalMutationResult> recordManualActual(
    String goalId,
    F44GoalManualActualInput input, {
    required int version,
    required String operationId,
  }) async {
    final body = await _request(
      'POST',
      '$_collection/$goalId/actuals',
      headers: {
        'if-match': '$version',
        'x-operation-id': operationId,
      },
      body: {
        'effective_on': input.effectiveOn,
        'actual': input.actual,
        'source': input.source,
        'revision_version': input.revisionVersion,
        if (input.sourceReference != null)
          'source_reference': input.sourceReference,
        if (input.note != null) 'note': input.note,
      },
    );
    return _mutationResult(body, actualId: _actualId(body));
  }

  @override
  Future<F44GoalMutationResult> review(
    String goalId,
    F44GoalReviewInput input, {
    required int version,
    required String operationId,
  }) async {
    final body = await _request(
      'POST',
      '$_collection/$goalId/review',
      headers: {
        'if-match': '$version',
        'x-operation-id': operationId,
      },
      body: {
        'actual_id': input.actualId,
        'decision': input.decision.name,
        if (input.note != null) 'note': input.note,
      },
    );
    return _mutationResult(body, actualId: _actualId(body));
  }

  @override
  Future<F44GoalMutationResult> close(
    String goalId, {
    required int version,
    required String operationId,
  }) async {
    final body = await _request(
      'POST',
      '$_collection/$goalId/close',
      headers: {
        'if-match': '$version',
        'x-operation-id': operationId,
      },
    );
    return _mutationResult(body);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final request = http.Request(
      method,
      host.base.replace(
        path: path,
        queryParameters: query.isEmpty ? null : query,
      ),
    )
      ..followRedirects = false
      ..headers.addAll(headers)
      ..headers['accept'] = 'application/json'
      ..headers['authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      final response = await http.Response.fromStream(
        await host.client.send(request),
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode == 401) {
        throw const HostError(ApiFailure.unauthorized);
      }
      if (response.statusCode == 403) {
        throw const HostError(ApiFailure.forbidden);
      }
      if (response.statusCode == 409) {
        throw const HostError(ApiFailure.conflict, code: 'employee_goal_conflict');
      }
      if (response.statusCode == 429) {
        throw const HostError(ApiFailure.rateLimited);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const HostError(ApiFailure.unavailable);
      }
      if (response.bodyBytes.isEmpty) return const {};
      return Map<String, dynamic>.from(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map,
      );
    } on TimeoutException {
      throw const HostError(ApiFailure.unavailable);
    } on http.ClientException {
      throw const HostError(ApiFailure.unavailable);
    }
  }

  Map<String, dynamic> _revisionBody(F44GoalRevisionInput input) => {
    'scope_kind': _scopeKey(input.scope.type),
    if (input.scope.type == F44GoalScopeType.employee)
      'employee_id': input.scope.id,
    if (input.scope.type == F44GoalScopeType.team) 'team_id': input.scope.id,
    if (input.scope.type == F44GoalScopeType.branch)
      'branch_id': input.scope.id,
    'owner_employee_id': input.ownerEmployeeId,
    'participant_employee_ids': input.participantEmployeeIds,
    'title': input.title,
      if (input.description != null) 'description': input.description,
    'period_start': input.periodStart,
    'period_end': input.periodEnd,
    'effective_from': input.effectiveFrom,
    'baseline': input.baseline,
    'target': input.target,
    'unit': input.unit,
    'direction': input.direction,
    if (input.weight != null) 'weight_percent': input.weight,
  };

  Map<String, dynamic> _revisionPatchBody(F44GoalRevisionInput input) => {
    'owner_employee_id': input.ownerEmployeeId,
    'participant_employee_ids': input.participantEmployeeIds,
    'title': input.title,
    if (input.description != null) 'description': input.description,
    'period_start': input.periodStart,
    'period_end': input.periodEnd,
    'effective_from': input.effectiveFrom,
    'baseline': input.baseline,
    'target': input.target,
    'unit': input.unit,
    'direction': input.direction,
    if (input.weight != null) 'weight_percent': input.weight,
  };

  F44GoalRecord _listRecord(
    Map<String, dynamic> row, {
    required List<F44GoalScope> scopes,
    required Map<String, String> employeeLabels,
  }) {
    final currentRevision = row['current_revision'] as int;
    final scope = _findScope(
      scopes,
      row['scope_kind'] as String,
      row['scope_id'] as String?,
    );
    final ownerId = row['owner_employee_id'] as String;
    return F44GoalRecord(
      id: row['id'] as String,
      scope: scope,
      ownerEmployeeId: ownerId,
      ownerLabel: employeeLabels[ownerId] ?? '',
      participantEmployeeIds: const [],
      participantLabels: const [],
      title: row['title'] as String,
      description: '',
      periodStart: row['period_start'] as String,
      periodEnd: row['period_end'] as String,
      effectiveFrom: '',
      baseline: '',
      target: '',
      unit: row['unit'] as String,
      direction: row['direction'] as String,
      sourceKind: 'manual',
      weightPercent: null,
      status: row['status'] as String,
      version: row['version'] as int,
      currentRevisionVersion: currentRevision,
      capabilities: const F44GoalCapabilities(),
      actuals: const [],
    );
  }

  F44GoalRecord _detailRecord(
    Map<String, dynamic> row, {
    required Map<String, dynamic> capabilities,
    required List<F44GoalScope> scopes,
    required Map<String, String> employeeLabels,
  }) {
    final revision = Map<String, dynamic>.from(row['current_revision'] as Map);
    final ownerId = row['owner_employee_id'] as String;
    final participantIds = (row['participant_employee_ids'] as List).cast<String>();
    final scope = _findScope(
      scopes,
      row['scope_kind'] as String,
      row['scope_id'] as String?,
    );
    final actuals = (row['actuals'] as List)
        .map((value) {
          final actual = Map<String, dynamic>.from(value as Map);
          return F44GoalResultEntry(
            id: actual['actual_id'] as String,
            revisionVersion: actual['revision_version'] as int,
            actual: actual['actual'].toString(),
            source: actual['source'] as String,
            effectiveOn: actual['effective_on'] as String,
            recordedAt: actual['submitted_at'] as String,
            decision: actual['decision'] as String?,
            sourceReference: actual['source_reference'] as String?,
            note: actual['note'] as String?,
            reviewedAt: actual['reviewed_at'] as String?,
            reviewNote: actual['review_note'] as String?,
          );
        })
        .toList();
    return F44GoalRecord(
      id: row['id'] as String,
      scope: scope,
      ownerEmployeeId: ownerId,
      ownerLabel: employeeLabels[ownerId] ?? '',
      participantEmployeeIds: participantIds,
      participantLabels: [
        for (final id in participantIds)
          if (employeeLabels[id] != null) employeeLabels[id]!,
      ],
      title: revision['title'] as String,
      description: revision['description'] as String? ?? '',
      periodStart: revision['period_start'] as String,
      periodEnd: revision['period_end'] as String,
      effectiveFrom: revision['effective_from'] as String,
      baseline: revision['baseline'].toString(),
      target: revision['target'].toString(),
      unit: revision['unit'] as String,
      direction: revision['direction'] as String,
      sourceKind: 'manual',
      weightPercent: revision['weight_percent']?.toString(),
      status: row['status'] as String,
      version: row['version'] as int,
      currentRevisionVersion: revision['revision'] as int,
      capabilities: F44GoalCapabilities(
        canRevise: capabilities['can_revise'] == true,
        canAssign: capabilities['can_assign'] == true,
        canSubmitActual: capabilities['can_submit_actual'] == true,
        canReview: capabilities['can_review'] == true,
        canClose: capabilities['can_close'] == true,
      ),
      actuals: actuals,
    );
  }

  F44GoalAuditEntry _historyEntry(Map<String, dynamic> row) => F44GoalAuditEntry(
    kind: row['kind'] as String,
    action: switch (row['kind']) {
      'revision' => 'revision',
      'event' => row['event_type'] as String,
      'actual' => row['decision'] == null
          ? 'actual_recorded'
          : 'actual_${row['decision']}',
      'review' => 'actual_${row['decision']}',
      _ => row['kind'] as String,
    },
    version: row['version'] as int? ?? row['revision_version'] as int?,
    occurredAt: row['occurred_at'] as String? ??
        row['recorded_at'] as String? ??
        row['submitted_at'] as String? ??
        row['reviewed_at'] as String,
    note: row['note'] as String? ?? row['review_note'] as String?,
    summary: row['kind'] == 'revision'
        ? (row['revision'] as Map?)?['title'] as String?
        : row['kind'] == 'actual'
        ? row['actual']?.toString()
        : null,
  );

  F44GoalMutationResult _mutationResult(
    Map<String, dynamic> body, {
    String? actualId,
  }) {
    final goal = Map<String, dynamic>.from(body['goal'] as Map);
    return F44GoalMutationResult(
      goalId: goal['id'] as String,
      status: goal['status'] as String,
      version: goal['version'] as int,
      actualId: actualId ?? _actualId(body),
    );
  }

  String? _actualId(Map<String, dynamic> body) {
    final actual = body['actual'];
    if (actual is Map) return actual['actual_id'] as String?;
    final review = body['review'];
    if (review is Map) return review['actual_id'] as String?;
    return null;
  }

  Map<String, String> _scopeQuery(F44GoalScope? scope) {
    if (scope == null) return const {};
    if (scope.type == F44GoalScopeType.team) {
      throw const FormatException(
        'Team goal scope is unavailable pending an approved choice source',
      );
    }
    if (scope.type == F44GoalScopeType.company) {
      if (scope.id != null) {
        throw const FormatException('Company goal scope cannot have a target ID');
      }
      return const {'scope_kind': 'company'};
    }
    final id = scope.id;
    if (id == null || id.trim().isEmpty) {
      throw const FormatException('A target ID is required for this goal scope');
    }
    final targetKey = switch (scope.type) {
      F44GoalScopeType.employee => 'employee_id',
      F44GoalScopeType.branch => 'branch_id',
      F44GoalScopeType.team => throw StateError('Handled above'),
      F44GoalScopeType.company => throw StateError('Handled above'),
    };
    return {'scope_kind': _scopeKey(scope.type), targetKey: id};
  }

  F44GoalScope _findScope(
    List<F44GoalScope> scopes,
    String kind,
    String? id,
  ) {
    final type = _scopeType(kind);
    for (final scope in scopes) {
      if (scope.type == type && scope.id == id) return scope;
    }
    if (type == F44GoalScopeType.company) {
      return const F44GoalScope(
        type: F44GoalScopeType.company,
        id: null,
        label: 'Company',
        names: {'ar': 'الشركة', 'en': 'Company', 'fr': 'Entreprise'},
      );
    }
    if (id == null || id.isEmpty) {
      throw const FormatException('Missing exact goal scope ID');
    }
    return F44GoalScope(type: type, id: id, label: id);
  }

  String _scopeKey(F44GoalScopeType type) => switch (type) {
    F44GoalScopeType.employee => 'employee',
    F44GoalScopeType.team => 'team',
    F44GoalScopeType.branch => 'branch',
    F44GoalScopeType.company => 'company',
  };

  F44GoalScopeType _scopeType(String key) => switch (key) {
    'employee' => F44GoalScopeType.employee,
    'team' => F44GoalScopeType.team,
    'branch' => F44GoalScopeType.branch,
    'company' => F44GoalScopeType.company,
    _ => throw const HostError(ApiFailure.unavailable),
  };
}
