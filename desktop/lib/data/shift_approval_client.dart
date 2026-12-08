import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class ShiftApprovalStage {
  const ShiftApprovalStage({required this.step, required this.reviewerUserId});

  final int step;
  final String reviewerUserId;

  factory ShiftApprovalStage.fromJson(Map<String, dynamic> json) =>
      ShiftApprovalStage(
        step: json['step'] as int,
        reviewerUserId: json['reviewer_user_id'] as String,
      );
}

class ShiftApprovalPolicy {
  const ShiftApprovalPolicy({
    required this.id,
    required this.branchId,
    required this.version,
    required this.active,
    required this.stages,
  });

  final String id;
  final String? branchId;
  final int version;
  final bool active;
  final List<ShiftApprovalStage> stages;

  factory ShiftApprovalPolicy.fromJson(Map<String, dynamic> json) =>
      ShiftApprovalPolicy(
        id: json['id'] as String,
        branchId: json['branch_id'] as String?,
        version: json['version'] as int,
        active: json['active'] as bool,
        stages: (json['stages'] as List)
            .map((row) => ShiftApprovalStage.fromJson(
                  Map<String, dynamic>.from(row as Map),
                ))
            .toList(),
      );
}

class ShiftApprovalReviewer {
  const ShiftApprovalReviewer({required this.userId, required this.displayName});

  final String userId;
  final String displayName;

  factory ShiftApprovalReviewer.fromJson(Map<String, dynamic> json) =>
      ShiftApprovalReviewer(
        userId: json['user_id'] as String,
        displayName: json['display_name'] as String,
      );
}

class ShiftReviewRequest {
  const ShiftReviewRequest({
    required this.id,
    required this.kind,
    required this.effectiveOn,
    required this.status,
    required this.version,
    required this.requesterEmployeeNo,
    required this.branchIds,
    required this.approvalStep,
    required this.approvalSteps,
    required this.policyVersions,
    this.peerEmployeeNo,
    this.change,
  });

  final String id;
  final String kind;
  final String effectiveOn;
  final String status;
  final int version;
  final String? requesterEmployeeNo;
  final String? peerEmployeeNo;
  final List<String?> branchIds;
  final int approvalStep;
  final int approvalSteps;
  final List<({String? branchId, int version})> policyVersions;
  final Map<String, dynamic>? change;

  factory ShiftReviewRequest.fromJson(Map<String, dynamic> json) =>
      ShiftReviewRequest(
        id: json['id'] as String,
        kind: json['kind'] as String,
        effectiveOn: json['effective_on'] as String,
        status: json['status'] as String,
        version: json['version'] as int,
        requesterEmployeeNo: json['requester_employee_no'] as String?,
        peerEmployeeNo: json['peer_employee_no'] as String?,
        branchIds: (json['branch_ids'] as List).cast<String?>(),
        approvalStep: json['approval_step'] as int,
        approvalSteps: json['approval_steps'] as int,
        policyVersions: (json['policy_versions'] as List)
            .map((raw) {
              final row = Map<String, dynamic>.from(raw as Map);
              return (
                branchId: row['branch_id'] as String?,
                version: row['version'] as int,
              );
            })
            .toList(),
        change: json['change'] is Map
            ? Map<String, dynamic>.from(json['change'] as Map)
            : null,
      );
}

class ShiftApprovalSnapshot {
  const ShiftApprovalSnapshot({required this.policies, required this.requests});

  final List<ShiftApprovalPolicy> policies;
  final List<ShiftReviewRequest> requests;
}

class ShiftApprovalClient {
  const ShiftApprovalClient(this.host);

  final HostClient host;

  Future<List<ShiftApprovalPolicy>> policies(
    String token,
    String companyId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/shift-approval-policies',
      token: token,
    );
    final rows = body['policies'];
    if (rows is! List) throw const FormatException('Invalid shift policies.');
    return rows
        .map((row) => ShiftApprovalPolicy.fromJson(
              Map<String, dynamic>.from(row as Map),
            ))
        .toList();
  }

  Future<List<ShiftApprovalReviewer>> eligibleReviewers(
    String token,
    String companyId, {
    required String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/shift-approval-policies/eligible-reviewers',
      token: token,
      query: {'branch_id': branchId ?? 'company'},
    );
    final rows = body['reviewers'];
    if (rows is! List) throw const FormatException('Invalid shift reviewers.');
    return rows
        .map((row) => ShiftApprovalReviewer.fromJson(
              Map<String, dynamic>.from(row as Map),
            ))
        .toList();
  }

  Future<ShiftApprovalPolicy> createPolicy(
    String token,
    String companyId, {
    required String? branchId,
    required List<String> reviewerUserIds,
    required String operationId,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$companyId/shift-approval-policies',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {
        'branch_id': branchId,
        'stages': [
          for (final userId in reviewerUserIds) {'reviewer_user_id': userId},
        ],
      },
    );
    return ShiftApprovalPolicy.fromJson(
      Map<String, dynamic>.from(body['policy'] as Map),
    );
  }

  Future<ShiftApprovalPolicy> updatePolicy(
    String token,
    String companyId,
    ShiftApprovalPolicy policy, {
    required List<String> reviewerUserIds,
    required bool active,
    required String operationId,
  }) async {
    final body = await _request(
      'PUT',
      '/v1/companies/$companyId/shift-approval-policies/${policy.id}',
      token: token,
      headers: {
        'if-match': '${policy.version}',
        'x-operation-id': operationId,
      },
      body: {
        'active': active,
        'stages': [
          for (final userId in reviewerUserIds) {'reviewer_user_id': userId},
        ],
      },
    );
    return ShiftApprovalPolicy.fromJson(
      Map<String, dynamic>.from(body['policy'] as Map),
    );
  }

  Future<List<ShiftReviewRequest>> reviewQueue(
    String token,
    String companyId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/shift-requests/review-queue',
      token: token,
    );
    final rows = body['requests'];
    if (rows is! List) throw const FormatException('Invalid shift queue.');
    return rows
        .map((row) => ShiftReviewRequest.fromJson(
              Map<String, dynamic>.from(row as Map),
            ))
        .toList();
  }

  Future<void> decide(
    String token,
    String companyId,
    ShiftReviewRequest request, {
    required bool approve,
    String? reason,
    required String operationId,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/shift-requests/${request.id}/approval-decision',
      token: token,
      headers: {
        'if-match': '${request.version}',
        'x-operation-id': operationId,
      },
      body: approve
          ? const {'decision': 'approved'}
          : {'decision': 'rejected', 'reason': reason},
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String token,
    Map<String, String> headers = const {},
    Map<String, String> query = const {},
    Object? body,
  }) async {
    final request = http.Request(
      method,
      host.base.replace(path: path, queryParameters: query),
    )..followRedirects = false;
    request.headers.addAll(headers);
    request.headers['accept'] = 'application/json';
    request.headers['authorization'] = 'Bearer $token';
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
      if (response.statusCode == 409 || response.statusCode == 412) {
        throw const HostError(ApiFailure.conflict);
      }
      if (response.statusCode == 429) {
        throw const HostError(ApiFailure.rateLimited);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const HostError(ApiFailure.unavailable);
      }
      if (response.bodyBytes.isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected an object response.');
      }
      return decoded;
    } on HostError {
      rethrow;
    } on TimeoutException {
      throw const HostError(ApiFailure.unavailable);
    } on SocketException {
      throw const HostError(ApiFailure.unavailable);
    } on http.ClientException {
      throw const HostError(ApiFailure.unavailable);
    }
  }
}
