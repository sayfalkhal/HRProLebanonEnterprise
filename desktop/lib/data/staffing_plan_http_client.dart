import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';
import 'staffing_plan_client.dart';

/// HTTP adapter for the frozen F08 v1 API contract.
final class HostStaffingPlanClient implements StaffingPlanClient {
  const HostStaffingPlanClient(this.host);

  final HostClient host;

  String _collection(String companyId) =>
      '/v1/companies/$companyId/staffing-plans';

  @override
  Future<StaffingPlanListResult> listPlans({
    required String token,
    required String companyId,
    String? periodStart,
    String? periodEnd,
    String? status,
    int limit = 100,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 200 || offset < 0 || offset > 100000) {
      throw ArgumentError('Invalid staffing plan list range');
    }
    final body = await _request(
      'GET',
      _collection(companyId),
      token: token,
      query: {
        if (periodStart != null) 'period_start': periodStart,
        if (periodEnd != null) 'period_end': periodEnd,
        if (status != null) 'status': status,
        'limit': limit.toString(),
        'offset': offset.toString(),
      },
    );
    final rows = body['staffing_plans'] as List;
    final capabilities = Map<String, dynamic>.from(
      body['capabilities'] as Map,
    );
    return StaffingPlanListResult(
      plans: rows
          .map(
            (row) => _planFromJson(
              Map<String, dynamic>.from(row as Map),
              detail: false,
            ),
          )
          .toList(growable: false),
      canCreate: capabilities['can_create'] == true,
      limit: body['limit'] as int,
      offset: body['offset'] as int,
    );
  }

  @override
  Future<StaffingPlanDetailResult> getPlan({
    required String token,
    required String companyId,
    required String planId,
  }) async {
    final body = await _request(
      'GET',
      _collection(companyId) + '/' + planId,
      token: token,
    );
    return _detailFromJson(body);
  }

  @override
  Future<StaffingPlanDetailResult> createPlan({
    required String token,
    required String companyId,
    required String operationId,
    required String periodStart,
    required String periodEnd,
  }) async {
    final receipt = await _request(
      'POST',
      _collection(companyId),
      token: token,
      operationId: operationId,
      body: {'period_start': periodStart, 'period_end': periodEnd},
    );
    return getPlan(
      token: token,
      companyId: companyId,
      planId: receipt['staffing_plan_id'] as String,
    );
  }

  @override
  Future<StaffingPlanDetailResult> updatePlan({
    required String token,
    required String companyId,
    required String planId,
    required int expectedVersion,
    required String operationId,
    required String periodStart,
    required String periodEnd,
  }) async {
    await _request(
      'PATCH',
      _collection(companyId) + '/' + planId,
      token: token,
      operationId: operationId,
      expectedVersion: expectedVersion,
      body: {'period_start': periodStart, 'period_end': periodEnd},
    );
    return getPlan(token: token, companyId: companyId, planId: planId);
  }

  @override
  Future<StaffingPlanDetailResult> createLine({
    required String token,
    required String companyId,
    required String planId,
    required int expectedPlanVersion,
    required String operationId,
    required StaffingPlanLineInput input,
  }) async {
    await _request(
      'POST',
      _collection(companyId) + '/' + planId + '/lines',
      token: token,
      operationId: operationId,
      expectedVersion: expectedPlanVersion,
      body: _lineBody(input),
    );
    return getPlan(token: token, companyId: companyId, planId: planId);
  }

  @override
  Future<StaffingPlanDetailResult> updateLine({
    required String token,
    required String companyId,
    required String planId,
    required String lineId,
    required int expectedPlanVersion,
    required String operationId,
    required StaffingPlanLineInput input,
  }) async {
    await _request(
      'PATCH',
      _collection(companyId) + '/' + planId + '/lines/' + lineId,
      token: token,
      operationId: operationId,
      expectedVersion: expectedPlanVersion,
      body: _lineBody(input),
    );
    return getPlan(token: token, companyId: companyId, planId: planId);
  }

  @override
  Future<StaffingPlanDetailResult> archivePlan({
    required String token,
    required String companyId,
    required String planId,
    required int expectedVersion,
    required String operationId,
  }) async {
    await _request(
      'POST',
      _collection(companyId) + '/' + planId + '/archive',
      token: token,
      operationId: operationId,
      expectedVersion: expectedVersion,
    );
    return getPlan(token: token, companyId: companyId, planId: planId);
  }

  Map<String, Object?> _lineBody(StaffingPlanLineInput input) {
    if (input.plannedHeadcount < 0 || input.plannedHeadcount > 2147483647) {
      throw ArgumentError.value(
        input.plannedHeadcount,
        'plannedHeadcount',
        'Must be between 0 and 2,147,483,647.',
      );
    }
    return {
      'department_id': input.departmentId,
      'job_title_id': input.jobTitleId,
      'planned_headcount': input.plannedHeadcount,
      'budget_amount': input.budgetAmount,
      'budget_currency': input.budgetCurrency,
      'need_note': input.needNote,
    };
  }

  StaffingPlanDetailResult _detailFromJson(Map<String, dynamic> body) {
    final plan = Map<String, dynamic>.from(body['staffing_plan'] as Map);
    final capabilities = Map<String, dynamic>.from(
      body['capabilities'] as Map,
    );
    return StaffingPlanDetailResult(
      plan: _planFromJson(
        plan,
        detail: true,
        canEditPlan: capabilities['can_edit_plan'] == true,
        canArchive: capabilities['can_archive'] == true,
        canCreateLine: capabilities['can_create_line'] == true,
      ),
    );
  }

  StaffingPlan _planFromJson(
    Map<String, dynamic> row, {
    required bool detail,
    bool canEditPlan = false,
    bool canArchive = false,
    bool canCreateLine = false,
  }) {
    final rawSummary = detail ? row['summary'] : null;
    final summary = rawSummary is Map
        ? Map<String, dynamic>.from(rawSummary)
        : row;
    final rawTotals = summary['budgets_by_currency'];
    final totals = rawTotals is List
        ? rawTotals
              .map((item) => Map<String, dynamic>.from(item as Map))
              .map(
                (item) => StaffingPlanBudgetTotal(
                  currency: item['currency'] as String,
                  amount: item['amount'] as String,
                ),
              )
              .toList(growable: false)
        : const <StaffingPlanBudgetTotal>[];
    final rawLines = detail && row['lines'] is List ? row['lines'] as List : const [];
    final lines = rawLines
        .map((item) => Map<String, dynamic>.from(item as Map))
        .map(
          (item) => StaffingPlanLine(
            id: item['id'] as String,
            departmentId: item['department_id'] as String,
            jobTitleId: item['job_title_id'] as String?,
            plannedHeadcount: item['planned_headcount'] as int,
            budgetAmount: item['budget_amount'] as String,
            budgetCurrency: item['budget_currency'] as String,
            needNote: item['need_note'] as String?,
            version: item['version'] as int,
            canManage: item['can_manage'] == true,
            createdAt: item['created_at'] as String?,
            updatedAt: item['updated_at'] as String?,
          ),
        )
        .toList(growable: false);
    return StaffingPlan(
      id: row['id'] as String,
      companyId: row['company_id'] as String,
      periodStart: row['period_start'] as String,
      periodEnd: row['period_end'] as String,
      status: row['status'] as String,
      version: row['version'] as int,
      createdAt: row['created_at'] as String,
      updatedAt: row['updated_at'] as String,
      lineCount: row['line_count'] as int? ?? lines.length,
      plannedHeadcount:
          summary['planned_headcount'] as int? ??
          row['planned_headcount'] as int? ??
          0,
      budgetsByCurrency: totals,
      lines: lines,
      canEditPlan: canEditPlan,
      canArchive: canArchive,
      canCreateLine: canCreateLine,
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String token,
    Map<String, String> query = const {},
    Map<String, Object?>? body,
    String? operationId,
    int? expectedVersion,
  }) async {
    final request = http.Request(
      method,
      host.base.replace(path: path, queryParameters: query.isEmpty ? null : query),
    )
      ..followRedirects = false
      ..headers.addAll({
        'accept': 'application/json',
        'authorization': 'Bearer ' + token,
        if (operationId != null) 'x-operation-id': operationId,
        if (expectedVersion != null) 'if-match': expectedVersion.toString(),
      });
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
      if (response.statusCode == 403 || response.statusCode == 404) {
        throw const HostError(ApiFailure.forbidden);
      }
      if (response.statusCode == 409) {
        throw const HostError(ApiFailure.conflict);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const HostError(ApiFailure.unavailable);
      }
      if (response.bodyBytes.isEmpty) return const {};
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      return Map<String, dynamic>.from(decoded as Map);
    } on TimeoutException {
      throw const HostError(ApiFailure.unavailable);
    } on http.ClientException {
      throw const HostError(ApiFailure.unavailable);
    }
  }
}

