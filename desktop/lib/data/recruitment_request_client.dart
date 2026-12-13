import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class RecruitmentRequestRecord {
  const RecruitmentRequestRecord(this.json);
  final Map<String, dynamic> json;

  String get id => json['id'] as String;
  String get status => json['status'] as String? ?? 'unknown';
  int get version => json['version'] as int? ?? 0;
  String get departmentId => json['department_id'] as String;
  String? get jobTitleId => json['job_title_id'] as String?;
  int get requestedHeadcount => json['requested_headcount'] as int? ?? 0;
  String get reason => json['reason'] as String? ?? '';
  String? get budgetAmount => json['budget_amount'] as String?;
  String? get budgetCurrency => json['budget_currency'] as String?;
  String? get staffingPlanLineId => json['staffing_plan_line_id'] as String?;
  Map<String, dynamic>? get staffingPlanLine =>
      json['staffing_plan_line'] is Map
          ? Map<String, dynamic>.from(json['staffing_plan_line'] as Map)
          : null;
  bool get headcountExceptionRequested =>
      json['headcount_exception_requested'] == true;
  String? get headcountExceptionReason =>
      json['headcount_exception_reason'] as String?;
  bool get budgetExceptionRequested =>
      json['budget_exception_requested'] == true;
  String? get budgetExceptionReason =>
      json['budget_exception_reason'] as String?;
  Map<String, dynamic> get capabilities =>
      json['capabilities'] is Map
          ? Map<String, dynamic>.from(json['capabilities'] as Map)
          : const {};

  factory RecruitmentRequestRecord.fromJson(Map<String, dynamic> value) =>
      RecruitmentRequestRecord(Map<String, dynamic>.from(value));
}

class RecruitmentRequestDetail {
  const RecruitmentRequestDetail({
    required this.request,
    required this.approvalSteps,
    required this.events,
    required this.capabilities,
    this.headcountReservation,
  });

  final RecruitmentRequestRecord request;
  final List<Map<String, dynamic>> approvalSteps;
  final List<Map<String, dynamic>> events;
  final Map<String, dynamic> capabilities;
  final Map<String, dynamic>? headcountReservation;

  factory RecruitmentRequestDetail.fromJson(Map<String, dynamic> value) =>
      RecruitmentRequestDetail(
        request: RecruitmentRequestRecord.fromJson(
          Map<String, dynamic>.from(value['recruitment_request'] as Map),
        ),
        approvalSteps: (value['approval_steps'] as List? ?? const [])
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(),
        events: (value['events'] as List? ?? const [])
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(),
        capabilities: value['capabilities'] is Map
            ? Map<String, dynamic>.from(value['capabilities'] as Map)
            : const {},
        headcountReservation: value['headcount_reservation'] is Map
            ? Map<String, dynamic>.from(value['headcount_reservation'] as Map)
            : null,
      );
}

class RecruitmentRequestPageResult {
  const RecruitmentRequestPageResult({
    required this.items,
    required this.capabilities,
  });
  final List<RecruitmentRequestRecord> items;
  final Map<String, dynamic> capabilities;
}

class RecruitmentRequestClient {
  const RecruitmentRequestClient(this.host);
  final HostClient host;

  String _path(String company, [String? suffix]) =>
      '/v1/companies/$company/recruitment/requests${suffix ?? ''}';

  Future<RecruitmentRequestPageResult> list(
    String token,
    String company, {
    String? status,
  }) async {
    final body = await _request(
      'GET',
      _path(company),
      token: token,
      query: {'limit': '100', 'offset': '0', if (status != null) 'status': status},
    );
    final items = (body['recruitment_requests'] as List? ?? const [])
        .map((row) =>
            RecruitmentRequestRecord.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();
    return RecruitmentRequestPageResult(
      items: items,
      capabilities: body['capabilities'] is Map
          ? Map<String, dynamic>.from(body['capabilities'] as Map)
          : const {},
    );
  }

  Future<RecruitmentRequestDetail> detail(
    String token,
    String company,
    String requestId,
  ) async =>
      RecruitmentRequestDetail.fromJson(
        await _request('GET', _path(company, '/$requestId'), token: token),
      );

  Future<RecruitmentRequestRecord> create(
    String token,
    String company,
    String operationId, {
    required String staffingPlanLineId,
    required String departmentId,
    String? jobTitleId,
    required int requestedHeadcount,
    required String reason,
    String? budgetAmount,
    String? budgetCurrency,
    required List<Map<String, dynamic>> budgetAllocationRanges,
    bool headcountExceptionRequested = false,
    String? headcountExceptionReason,
    bool budgetExceptionRequested = false,
    String? budgetExceptionReason,
  }) async {
    if (headcountExceptionRequested &&
        (headcountExceptionReason == null ||
            headcountExceptionReason.trim().isEmpty)) {
      throw ArgumentError.value(
        headcountExceptionReason,
        'headcountExceptionReason',
        'A reason is required when requesting a headcount exception.',
      );
    }
    if (budgetExceptionRequested &&
        (budgetExceptionReason == null ||
            budgetExceptionReason.trim().isEmpty)) {
      throw ArgumentError.value(
        budgetExceptionReason,
        'budgetExceptionReason',
        'A reason is required when requesting a budget exception.',
      );
    }
    final body = await _request(
      'POST',
      _path(company),
      token: token,
      operationId: operationId,
      body: {
        'staffing_plan_line_id': staffingPlanLineId,
        'department_id': departmentId,
        'job_title_id': jobTitleId,
        'requested_headcount': requestedHeadcount,
        'reason': reason,
        'budget_amount': budgetAmount,
        'budget_currency': budgetCurrency,
        'budget_allocation_ranges': budgetAllocationRanges,
        'headcount_exception_requested': headcountExceptionRequested,
        'headcount_exception_reason': headcountExceptionRequested
            ? headcountExceptionReason?.trim()
            : null,
        'budget_exception_requested': budgetExceptionRequested,
        'budget_exception_reason': budgetExceptionRequested
            ? budgetExceptionReason?.trim()
            : null,
      },
    );
    return RecruitmentRequestRecord.fromJson(body);
  }

  Future<RecruitmentRequestDetail> updateDraft(
    String token,
    String company,
    RecruitmentRequestRecord request, {
    required Map<String, dynamic> capabilities,
    required int requestedHeadcount,
    required String reason,
    String? jobTitleId,
    String? budgetAmount,
    String? budgetCurrency,
    required List<Map<String, dynamic>> budgetAllocationRanges,
    bool headcountExceptionRequested = false,
    String? headcountExceptionReason,
    bool budgetExceptionRequested = false,
    String? budgetExceptionReason,
  }) async {
    if (request.status != 'draft') {
      throw const HostError(ApiFailure.conflict);
    }
    if (capabilities['can_edit_draft'] != true) {
      throw const HostError(ApiFailure.forbidden);
    }
    if (requestedHeadcount < 1) {
      throw ArgumentError.value(requestedHeadcount, 'requestedHeadcount');
    }
    if (reason.trim().isEmpty) {
      throw ArgumentError.value(reason, 'reason', 'A reason is required.');
    }
    if ((budgetAmount == null) != (budgetCurrency == null)) {
      throw ArgumentError('Budget amount and currency must be supplied together.');
    }
    if (headcountExceptionRequested &&
        (headcountExceptionReason == null ||
            headcountExceptionReason.trim().isEmpty)) {
      throw ArgumentError.value(
        headcountExceptionReason,
        'headcountExceptionReason',
        'A reason is required when requesting a headcount exception.',
      );
    }
    if (budgetExceptionRequested &&
        (budgetExceptionReason == null ||
            budgetExceptionReason.trim().isEmpty)) {
      throw ArgumentError.value(
        budgetExceptionReason,
        'budgetExceptionReason',
        'A reason is required when requesting a budget exception.',
      );
    }

    await _request(
      'PATCH',
      _path(company, '/${request.id}'),
      token: token,
      operationId: newOperationId(),
      version: request.version,
      body: {
        'job_title_id': jobTitleId,
        'requested_headcount': requestedHeadcount,
        'reason': reason.trim(),
        'budget_amount': budgetAmount,
        'budget_currency': budgetCurrency,
        'budget_allocation_ranges': budgetAllocationRanges,
        'headcount_exception_requested': headcountExceptionRequested,
        'headcount_exception_reason': headcountExceptionRequested
            ? headcountExceptionReason?.trim()
            : null,
        'budget_exception_requested': budgetExceptionRequested,
        'budget_exception_reason': budgetExceptionRequested
            ? budgetExceptionReason?.trim()
            : null,
      },
    );
    return detail(token, company, request.id);
  }

  Future<RecruitmentRequestDetail> submit(
    String token,
    String company,
    RecruitmentRequestRecord request,
  ) async {
    await _request(
      'POST',
      _path(company, '/${request.id}/submit'),
      token: token,
      operationId: newOperationId(),
      version: request.version,
    );
    return detail(token, company, request.id);
  }

  Future<RecruitmentRequestDetail> decide(
    String token,
    String company,
    RecruitmentRequestRecord request, {
    required String decision,
    required String reason,
    required bool approveHeadcountException,
    required bool approveBudgetException,
  }) async {
    await _request(
      'POST',
      _path(company, '/${request.id}/decision'),
      token: token,
      operationId: newOperationId(),
      version: request.version,
      body: {
        'decision': decision,
        'reason': reason,
        'approve_headcount_exception': approveHeadcountException,
        'approve_budget_exception': approveBudgetException,
      },
    );
    return detail(token, company, request.id);
  }

  Future<RecruitmentRequestDetail> closeOrCancel(
    String token,
    String company,
    RecruitmentRequestRecord request, {
    required String action,
    required String reason,
  }) async {
    await _request(
      'POST',
      _path(company, '/${request.id}/$action'),
      token: token,
      operationId: newOperationId(),
      version: request.version,
      body: {'reason': reason},
    );
    return detail(token, company, request.id);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String token,
    Map<String, String>? query,
    String? operationId,
    int? version,
    Object? body,
  }) async {
    final request = http.Request(
      method,
      host.base.replace(path: path, queryParameters: query),
    )..followRedirects = false;
    request.headers.addAll({
      'accept': 'application/json',
      'authorization': 'Bearer $token',
      if (operationId != null) 'x-operation-id': operationId,
      if (version != null) 'if-match': '$version',
      if (body != null) 'content-type': 'application/json',
    });
    if (body != null) request.body = jsonEncode(body);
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
        Object? decodedError;
        try {
          decodedError = jsonDecode(utf8.decode(response.bodyBytes));
        } on FormatException {
          decodedError = null;
        }
        final errorCode = decodedError is Map<String, dynamic>
            ? decodedError['error']
            : null;
        throw HostError(
          ApiFailure.conflict,
          code: errorCode ==
                  'recruitment_request_close_blocked_by_open_assignment'
              ? errorCode as String
              : null,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const HostError(ApiFailure.unavailable);
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid recruitment request response.');
      }
      return decoded;
    } on HostError {
      rethrow;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const HostError(ApiFailure.unavailable);
    }
  }
}
