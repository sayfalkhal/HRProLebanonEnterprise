import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class TravelRequestRecord {
  const TravelRequestRecord({
    required this.id,
    required this.employeeId,
    required this.destination,
    required this.businessPurpose,
    required this.departureOn,
    required this.returnOn,
    required this.branchId,
    required this.projectId,
    required this.costCenterId,
    required this.estimatedAmount,
    required this.estimatedCurrency,
    required this.status,
    required this.version,
    required this.currentRevision,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id, employeeId, destination, businessPurpose;
  final String departureOn, returnOn, status, createdAt, updatedAt;
  final String? branchId, projectId, costCenterId, estimatedAmount, estimatedCurrency;
  final int version, currentRevision;

  factory TravelRequestRecord.fromJson(Map<String, dynamic> json) =>
      TravelRequestRecord(
        id: json['id'] as String,
        employeeId: json['employee_id'] as String,
        destination: json['destination'] as String,
        businessPurpose: json['business_purpose'] as String,
        departureOn: json['departure_on'] as String,
        returnOn: json['return_on'] as String,
        branchId: json['branch_id'] as String?,
        projectId: json['project_id'] as String?,
        costCenterId: json['cost_center_id'] as String?,
        estimatedAmount: json['estimated_amount'] as String?,
        estimatedCurrency: json['estimated_currency'] as String?,
        status: json['status'] as String,
        version: json['version'] as int,
        currentRevision: json['current_revision'] as int,
        createdAt: json['created_at'] as String,
        updatedAt: json['updated_at'] as String,
      );
}

class TravelRequestCapabilities {
  const TravelRequestCapabilities({
    required this.canRead,
    required this.canManage,
    required this.canReview,
  });

  final bool canRead, canManage, canReview;

  factory TravelRequestCapabilities.fromJson(Map<String, dynamic> json) =>
      TravelRequestCapabilities(
        canRead: json['can_read'] == true,
        canManage: json['can_manage'] == true,
        canReview: json['can_review'] == true,
      );
}

class TravelRequestsResult {
  const TravelRequestsResult({required this.requests, required this.capabilities});

  final List<TravelRequestRecord> requests;
  final TravelRequestCapabilities capabilities;

  factory TravelRequestsResult.fromJson(Map<String, dynamic> json) =>
      TravelRequestsResult(
        requests: (json['requests'] as List)
            .map(
              (row) => TravelRequestRecord.fromJson(
                Map<String, dynamic>.from(row as Map),
              ),
            )
            .toList(),
        capabilities: TravelRequestCapabilities.fromJson(
          Map<String, dynamic>.from(json['capabilities'] as Map),
        ),
      );
}

class TravelManagedBranch {
  const TravelManagedBranch({
    required this.id,
    required this.code,
    required this.names,
  });

  final String id;
  final String code;
  final Map<String, String> names;

  factory TravelManagedBranch.fromJson(Map<String, dynamic> json) =>
      TravelManagedBranch(
        id: json['id'] as String,
        code: json['code'] as String,
        names: {
          'ar': json['name_ar'] as String,
          'en': json['name_en'] as String,
          'fr': json['name_fr'] as String,
        },
      );
}

class TravelManagedBranchesResult {
  const TravelManagedBranchesResult({
    required this.branches,
    required this.canManageCompany,
    required this.canManageBranch,
  });

  final List<TravelManagedBranch> branches;
  final bool canManageCompany;
  final bool canManageBranch;

  factory TravelManagedBranchesResult.fromJson(Map<String, dynamic> json) {
    final capabilities = Map<String, dynamic>.from(json['capabilities'] as Map);
    return TravelManagedBranchesResult(
      branches: (json['branches'] as List)
          .map((row) => TravelManagedBranch.fromJson(
                Map<String, dynamic>.from(row as Map),
              ))
          .toList(growable: false),
      canManageCompany: capabilities['can_manage_company'] == true,
      canManageBranch: capabilities['can_manage_branch'] == true,
    );
  }
}

class TravelRequestClient {
  const TravelRequestClient(this.host);

  final HostClient host;

  Future<TravelManagedBranchesResult> managedBranches(
    String token,
    String companyId,
  ) async => TravelManagedBranchesResult.fromJson(
    await _request(
      'GET',
      '/v1/companies/$companyId/travel/branches',
      token: token,
    ),
  );

  Future<TravelRequestsResult> list(
    String token,
    String companyId, {
    required String employeeId,
  }) async => TravelRequestsResult.fromJson(
    await _request(
      'GET',
      '/v1/companies/$companyId/travel/requests',
      token: token,
      queryParameters: {'employee_id': employeeId},
    ),
  );

  Future<void> create(
    String token,
    String companyId,
    String operationId, {
    required String employeeId,
    required String destination,
    required String businessPurpose,
    required String departureOn,
    required String returnOn,
    required String? branchId,
    required String? projectId,
    required String? costCenterId,
    required String? estimatedAmount,
    required String? estimatedCurrency,
    required String status,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/travel/requests',
      token: token,
      headers: {'x-operation-id': operationId},
      body: _body(
        employeeId: employeeId,
        destination: destination,
        businessPurpose: businessPurpose,
        departureOn: departureOn,
        returnOn: returnOn,
        branchId: branchId,
        projectId: projectId,
        costCenterId: costCenterId,
        estimatedAmount: estimatedAmount,
        estimatedCurrency: estimatedCurrency,
        status: status,
      ),
    );
  }

  Future<void> updateDraft(
    String token,
    String companyId,
    String requestId,
    int version,
    String operationId, {
    required String employeeId,
    required String destination,
    required String businessPurpose,
    required String departureOn,
    required String returnOn,
    required String? branchId,
    required String? projectId,
    required String? costCenterId,
    required String? estimatedAmount,
    required String? estimatedCurrency,
    required String status,
  }) async {
    await _request(
      'PATCH',
      '/v1/companies/$companyId/travel/requests/$requestId',
      token: token,
      headers: {
        'if-match': '$version',
        'x-operation-id': operationId,
      },
      body: _body(
        employeeId: employeeId,
        destination: destination,
        businessPurpose: businessPurpose,
        departureOn: departureOn,
        returnOn: returnOn,
        branchId: branchId,
        projectId: projectId,
        costCenterId: costCenterId,
        estimatedAmount: estimatedAmount,
        estimatedCurrency: estimatedCurrency,
        status: status,
      ),
    );
  }

  Future<void> submit(
    String token,
    String companyId,
    String requestId,
    int version,
    String operationId,
  ) => _transition(token, companyId, requestId, 'submit', version, operationId);

  Future<void> cancel(
    String token,
    String companyId,
    String requestId,
    int version,
    String operationId,
  ) => _transition(token, companyId, requestId, 'cancel', version, operationId);

  Future<void> _transition(
    String token,
    String companyId,
    String requestId,
    String action,
    int version,
    String operationId,
  ) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/travel/requests/$requestId/$action',
      token: token,
      headers: {
        'if-match': '$version',
        'x-operation-id': operationId,
      },
      body: const {},
    );
  }

  Map<String, Object?> _body({
    required String employeeId,
    required String destination,
    required String businessPurpose,
    required String departureOn,
    required String returnOn,
    required String? branchId,
    required String? projectId,
    required String? costCenterId,
    required String? estimatedAmount,
    required String? estimatedCurrency,
    required String status,
  }) => {
    'employee_id': employeeId,
    'destination': destination,
    'business_purpose': businessPurpose,
    'departure_on': departureOn,
    'return_on': returnOn,
    'branch_id': branchId,
    'project_id': projectId,
    'cost_center_id': costCenterId,
    'estimated_amount': estimatedAmount,
    'estimated_currency': estimatedCurrency,
    'status': status,
  };

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String token,
    Map<String, String> headers = const {},
    Map<String, String> queryParameters = const {},
    Object? body,
  }) async {
    final uri = host.base.replace(path: path, queryParameters: queryParameters);
    final request = http.Request(method, uri)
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
