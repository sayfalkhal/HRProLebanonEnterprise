import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class TravelApprovalBranch {
  const TravelApprovalBranch({
    required this.id,
    required this.code,
    required this.names,
  });

  final String id;
  final String code;
  final Map<String, String> names;

  String name(String locale) => names[locale] ?? names['en'] ?? code;

  factory TravelApprovalBranch.fromJson(Map<String, dynamic> row) =>
      TravelApprovalBranch(
        id: row['id'] as String,
        code: row['code'] as String,
        names: {
          for (final language in const ['ar', 'en', 'fr'])
            language: row['name_$language'] as String,
        },
      );
}

class TravelApprovalBranchesResult {
  const TravelApprovalBranchesResult({
    required this.branches,
    required this.canManageCompany,
    required this.canManageBranch,
  });

  final List<TravelApprovalBranch> branches;
  final bool canManageCompany;
  final bool canManageBranch;

  factory TravelApprovalBranchesResult.fromJson(Map<String, dynamic> body) =>
      TravelApprovalBranchesResult(
        branches: (body['branches'] as List)
            .map(
              (row) => TravelApprovalBranch.fromJson(
                Map<String, dynamic>.from(row as Map),
              ),
            )
            .toList(),
        canManageCompany:
            (body['capabilities'] as Map)['can_manage_company'] == true,
        canManageBranch:
            (body['capabilities'] as Map)['can_manage_branch'] == true,
      );
}

class TravelPolicyReviewer {
  const TravelPolicyReviewer({required this.userId, required this.username});

  final String userId;
  final String username;

  factory TravelPolicyReviewer.fromJson(Map<String, dynamic> row) =>
      TravelPolicyReviewer(
        userId: row['user_id'] as String,
        username: row['username'] as String,
      );
}

class TravelPolicyReviewersResult {
  const TravelPolicyReviewersResult({
    required this.reviewers,
    required this.canManage,
  });

  final List<TravelPolicyReviewer> reviewers;
  final bool canManage;

  factory TravelPolicyReviewersResult.fromJson(Map<String, dynamic> body) =>
      TravelPolicyReviewersResult(
        reviewers: (body['reviewers'] as List)
            .map(
              (row) => TravelPolicyReviewer.fromJson(
                Map<String, dynamic>.from(row as Map),
              ),
            )
            .toList(),
        canManage: (body['capabilities'] as Map)['can_manage'] == true,
      );
}

class TravelApprovalPolicy {
  const TravelApprovalPolicy({
    required this.id,
    required this.branchId,
    required this.reviewerUserIds,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String? branchId;
  final List<String> reviewerUserIds;
  final int version;
  final String createdAt;
  final String updatedAt;

  factory TravelApprovalPolicy.fromJson(Map<String, dynamic> row) =>
      TravelApprovalPolicy(
        id: row['id'] as String,
        branchId: row['branch_id'] as String?,
        reviewerUserIds: (row['reviewer_user_ids'] as List).cast<String>(),
        version: row['version'] as int,
        createdAt: row['created_at'] as String,
        updatedAt: row['updated_at'] as String,
      );
}

class TravelApprovalPoliciesResult {
  const TravelApprovalPoliciesResult({
    required this.policies,
    required this.canManage,
  });

  final List<TravelApprovalPolicy> policies;
  final bool canManage;

  factory TravelApprovalPoliciesResult.fromJson(Map<String, dynamic> body) =>
      TravelApprovalPoliciesResult(
        policies: (body['policies'] as List)
            .map(
              (row) => TravelApprovalPolicy.fromJson(
                Map<String, dynamic>.from(row as Map),
              ),
            )
            .toList(),
        canManage: (body['capabilities'] as Map)['can_manage'] == true,
      );
}

class TravelApprovalPolicyClient {
  const TravelApprovalPolicyClient(this.host);

  final HostClient host;

  Future<TravelApprovalBranchesResult> branches(
    String token,
    String companyId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/travel/branches',
      token: token,
    );
    return TravelApprovalBranchesResult.fromJson(body);
  }

  Future<TravelPolicyReviewersResult> reviewers(
    String token,
    String companyId, {
    String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/travel/reviewers',
      token: token,
      queryParameters: {if (branchId != null) 'branch_id': branchId},
    );
    return TravelPolicyReviewersResult.fromJson(body);
  }

  Future<TravelApprovalPoliciesResult> policies(
    String token,
    String companyId, {
    String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/travel/approval-policies',
      token: token,
      queryParameters: {if (branchId != null) 'branch_id': branchId},
    );
    return TravelApprovalPoliciesResult.fromJson(body);
  }

  Future<TravelApprovalPolicy> create(
    String token,
    String companyId,
    String operationId, {
    required String? branchId,
    required List<String> reviewerUserIds,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$companyId/travel/approval-policies',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {
        'branch_id': branchId,
        'reviewer_user_ids': reviewerUserIds,
      },
    );
    return TravelApprovalPolicy.fromJson(
      Map<String, dynamic>.from(body['policy'] as Map),
    );
  }

  Future<TravelApprovalPolicy> update(
    String token,
    String companyId,
    String policyId,
    int version,
    String operationId, {
    required String? branchId,
    required List<String> reviewerUserIds,
  }) async {
    final body = await _request(
      'PATCH',
      '/v1/companies/$companyId/travel/approval-policies/$policyId',
      token: token,
      headers: {
        'if-match': '$version',
        'x-operation-id': operationId,
      },
      body: {
        'branch_id': branchId,
        'reviewer_user_ids': reviewerUserIds,
      },
    );
    return TravelApprovalPolicy.fromJson(
      Map<String, dynamic>.from(body['policy'] as Map),
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String token,
    Map<String, String> queryParameters = const {},
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final request = http.Request(
      method,
      host.base.replace(
        path: path,
        queryParameters: queryParameters.isEmpty ? null : queryParameters,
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
        throw const HostError(ApiFailure.conflict);
      }
      if (response.statusCode == 429) {
        throw const HostError(ApiFailure.rateLimited);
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
