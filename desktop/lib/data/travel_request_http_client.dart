import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';
import 'travel_request_read_model.dart';

/// Read-only binding to the approved F43 travel request routes.
class HostTravelRequestClient implements TravelRequestClient {
  const HostTravelRequestClient({
    required this.host,
    required this.token,
    required this.companyId,
  });

  final HostClient host;
  final String token;
  final String companyId;

  String get _collection => '/v1/companies/$companyId/travel/requests';

  @override
  Future<List<TravelRequestSubject>> availableSubjects() async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/travel/read-subjects',
    );
    return [
      for (final row in (body['subjects'] as List)
          .map((value) => Map<String, dynamic>.from(value as Map)))
        TravelRequestSubject(
          id: row['id'] as String,
          employeeNo: row['employee_no'] as String,
        ),
    ];
  }

  @override
  Future<TravelRequestListResult> requestsForEmployee(String employeeId) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/travel/read-requests',
      query: {'employee_id': employeeId},
    );
    return TravelRequestListResult(
      requests: (body['requests'] as List)
          .map((row) => _record(Map<String, dynamic>.from(row as Map)))
          .toList(),
      capabilities: _capabilities(body['capabilities']),
    );
  }

  @override
  Future<TravelRequestDetail> detail(String requestId) async {
    final body = await _request('GET', '$_collection/$requestId');
    return TravelRequestDetail(
      request: _record(Map<String, dynamic>.from(body['request'] as Map)),
      approvalSteps: (body['approval_steps'] as List)
          .map((row) {
            final step = Map<String, dynamic>.from(row as Map);
            return TravelRequestApprovalStep(
              revision: step['revision'] as int,
              stepNumber: step['step_number'] as int,
              decision: step['decision'] as String?,
              reason: step['reason'] as String?,
              decidedAt: step['decided_at'] as String?,
            );
          })
          .toList(),
      events: (body['events'] as List)
          .map((row) {
            final event = Map<String, dynamic>.from(row as Map);
            return TravelRequestEvent(
              version: event['version'] as int,
              event: event['event'] as String,
              occurredAt: event['occurred_at'] as String,
            );
          })
          .toList(),
      capabilities: _capabilities(body['capabilities']),
      revisions: _revisionHistory(body['revisions']),
    );
  }

  List<TravelRequestRevision> _revisionHistory(Object? value) {
    // The projection was added additively to the authorized detail response.
    // Treat a response from an older server as empty history without widening
    // the fields accepted or displayed by the desktop.
    if (value == null) return const [];
    if (value is! List) throw const FormatException('Invalid travel revisions');
    return [
      for (final item in value)
        _revision(Map<String, dynamic>.from(item as Map)),
    ];
  }

  TravelRequestRevision _revision(Map<String, dynamic> row) {
    final revision = row['revision'];
    final revisionKind = row['revision_kind'];
    final branchId = row['branch_id'];
    final projectId = row['project_id'];
    final costCenterId = row['cost_center_id'];
    final destination = row['destination'];
    final purpose = row['business_purpose'];
    final departure = row['departure_on'];
    final returning = row['return_on'];
    final amount = row['estimated_amount'];
    final currency = row['estimated_currency'];
    final createdAt = row['created_at'];
    if (revision is! int ||
        revisionKind is! String ||
        !row.containsKey('branch_id') ||
        (branchId != null && branchId is! String) ||
        !row.containsKey('project_id') ||
        (projectId != null && projectId is! String) ||
        !row.containsKey('cost_center_id') ||
        (costCenterId != null && costCenterId is! String) ||
        destination is! String ||
        purpose is! String ||
        departure is! String ||
        returning is! String ||
        (amount != null && amount is! String) ||
        (currency != null && currency is! String) ||
        createdAt is! String) {
      throw const FormatException('Invalid travel estimate revision');
    }
    return TravelRequestRevision(
      revision: revision,
      revisionKind: revisionKind,
      branchId: branchId as String?,
      projectId: projectId as String?,
      costCenterId: costCenterId as String?,
      destination: destination,
      businessPurpose: purpose,
      departureOn: departure,
      returnOn: returning,
      estimatedAmount: amount as String?,
      estimatedCurrency: currency as String?,
      createdAt: createdAt,
    );
  }

  TravelRequestRecord _record(Map<String, dynamic> row) => TravelRequestRecord(
    id: row['id'] as String,
    employeeId: row['employee_id'] as String,
    branchId: row['branch_id'] as String?,
    destination: row['destination'] as String,
    businessPurpose: row['business_purpose'] as String,
    departureOn: row['departure_on'] as String,
    returnOn: row['return_on'] as String,
    projectId: row['project_id'] as String?,
    costCenterId: row['cost_center_id'] as String?,
    estimatedAmount: row['estimated_amount'] as String?,
    estimatedCurrency: row['estimated_currency'] as String?,
    status: row['status'] as String,
    version: row['version'] as int,
    currentRevision: row['current_revision'] as int,
    createdAt: row['created_at'] as String,
    updatedAt: row['updated_at'] as String,
  );

  TravelRequestCapabilities _capabilities(Object? value) {
    final capabilities = Map<String, dynamic>.from(value as Map);
    return TravelRequestCapabilities(
      canRead: capabilities['can_read'] == true,
      canManage: capabilities['can_manage'] == true,
      canReview: capabilities['can_review'] == true,
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String> query = const {},
  }) async {
    final request = http.Request(
      method,
      host.base.replace(
        path: path,
        queryParameters: query.isEmpty ? null : query,
      ),
    )
      ..followRedirects = false
      ..headers['accept'] = 'application/json'
      ..headers['authorization'] = 'Bearer $token';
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
        throw const HostError(ApiFailure.conflict, code: 'travel_conflict');
      }
      if (response.statusCode == 429) {
        throw const HostError(ApiFailure.rateLimited);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const HostError(ApiFailure.unavailable);
      }
      return Map<String, dynamic>.from(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map,
      );
    } on TimeoutException {
      throw const HostError(ApiFailure.unavailable);
    } on http.ClientException {
      throw const HostError(ApiFailure.unavailable);
    }
  }
}
