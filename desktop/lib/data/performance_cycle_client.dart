import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class PerformanceCycleRecord {
  const PerformanceCycleRecord({
    required this.id,
    required this.branchId,
    required this.title,
    required this.periodStart,
    required this.periodEnd,
    required this.status,
    required this.version,
  });

  final String id;
  final String? branchId;
  final String title;
  final String periodStart;
  final String periodEnd;
  final String status;
  final int version;

  factory PerformanceCycleRecord.fromJson(Map<String, dynamic> json) =>
      PerformanceCycleRecord(
        id: json['id'] as String,
        branchId: json['branch_id'] as String?,
        title: json['title'] as String,
        periodStart: json['period_start'] as String,
        periodEnd: json['period_end'] as String,
        status: json['status'] as String,
        version: json['version'] as int,
      );
}

class PerformanceCycleSubject {
  const PerformanceCycleSubject({
    required this.employeeId,
    required this.branchIdAtAssignment,
    required this.reviewerUserIds,
    required this.assignmentVersion,
  });

  final String employeeId;
  final String? branchIdAtAssignment;
  final List<String> reviewerUserIds;
  final int assignmentVersion;

  factory PerformanceCycleSubject.fromJson(Map<String, dynamic> json) =>
      PerformanceCycleSubject(
        employeeId: json['employee_id'] as String,
        branchIdAtAssignment: json['branch_id_at_assignment'] as String?,
        reviewerUserIds: (json['reviewer_user_ids'] as List).cast<String>(),
        assignmentVersion: json['assignment_version'] as int,
      );
}

class PerformanceCycleEvent {
  const PerformanceCycleEvent({
    required this.version,
    required this.action,
    required this.recordedAt,
  });

  final int version;
  final String action;
  final String recordedAt;

  factory PerformanceCycleEvent.fromJson(Map<String, dynamic> json) =>
      PerformanceCycleEvent(
        version: json['version'] as int,
        action: json['action'] as String,
        recordedAt: json['recorded_at'] as String,
      );
}

class PerformanceCycleDetail {
  const PerformanceCycleDetail({
    required this.cycle,
    required this.subjects,
    required this.events,
  });

  final PerformanceCycleRecord cycle;
  final List<PerformanceCycleSubject> subjects;
  final List<PerformanceCycleEvent> events;
}

class PerformanceCycleListResult {
  const PerformanceCycleListResult({
    required this.cycles,
    required this.canRead,
    required this.canManage,
  });

  final List<PerformanceCycleRecord> cycles;
  final bool canRead;
  final bool canManage;
}

abstract interface class PerformanceCycleClient {
  Future<PerformanceCycleListResult> list(
    String token,
    String companyId, {
    String? branchId,
  });

  Future<PerformanceCycleDetail> detail(
    String token,
    String companyId,
    String cycleId,
  );

  Future<void> create(
    String token,
    String companyId, {
    required String title,
    required String periodStart,
    required String periodEnd,
    String? branchId,
    required String operationId,
  });

  Future<void> assignSubject(
    String token,
    String companyId,
    String cycleId, {
    required String employeeId,
    required List<String> reviewerUserIds,
    required int version,
    required String operationId,
  });

  Future<void> transition(
    String token,
    String companyId,
    String cycleId, {
    required String action,
    required int version,
    required String operationId,
  });
}

/// Narrow F45 phase-one client. It supports cycle setup only and deliberately
/// exposes no review, assessment, scoring, or compensation operation.
class PerformanceCycleHttpClient implements PerformanceCycleClient {
  const PerformanceCycleHttpClient(this.host);

  final HostClient host;

  @override
  Future<PerformanceCycleListResult> list(
    String token,
    String companyId, {
    String? branchId,
  }) async {
    final query = branchId == null ? null : {'branch_id': branchId};
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/performance-cycles',
      token: token,
      query: query,
    );
    return PerformanceCycleListResult(
      cycles: (body['cycles'] as List)
          .map((row) => PerformanceCycleRecord.fromJson(
                Map<String, dynamic>.from(row as Map),
              ))
          .toList(),
      canRead: (body['capabilities'] as Map)['can_read'] == true,
      canManage: (body['capabilities'] as Map)['can_manage'] == true,
    );
  }

  @override
  Future<PerformanceCycleDetail> detail(
    String token,
    String companyId,
    String cycleId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/performance-cycles/$cycleId',
      token: token,
    );
    final cycle = PerformanceCycleRecord.fromJson(
      Map<String, dynamic>.from(body['cycle'] as Map),
    );
    return PerformanceCycleDetail(
      cycle: cycle,
      subjects: (body['subjects'] as List)
          .map((row) => PerformanceCycleSubject.fromJson(
                Map<String, dynamic>.from(row as Map),
              ))
          .toList(),
      events: (body['events'] as List)
          .map((row) => PerformanceCycleEvent.fromJson(
                Map<String, dynamic>.from(row as Map),
              ))
          .toList(),
    );
  }

  @override
  Future<void> create(
    String token,
    String companyId, {
    required String title,
    required String periodStart,
    required String periodEnd,
    String? branchId,
    required String operationId,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/performance-cycles',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {
        'branch_id': branchId,
        'title': title,
        'period_start': periodStart,
        'period_end': periodEnd,
      },
    );
  }

  @override
  Future<void> assignSubject(
    String token,
    String companyId,
    String cycleId, {
    required String employeeId,
    required List<String> reviewerUserIds,
    required int version,
    required String operationId,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/performance-cycles/$cycleId/subjects',
      token: token,
      headers: {
        'if-match': version.toString(),
        'x-operation-id': operationId,
      },
      body: {
        'employee_id': employeeId,
        'reviewer_user_ids': reviewerUserIds,
      },
    );
  }

  @override
  Future<void> transition(
    String token,
    String companyId,
    String cycleId, {
    required String action,
    required int version,
    required String operationId,
  }) async {
    if (action != 'open' && action != 'close') {
      throw ArgumentError.value(action, 'action');
    }
    await _request(
      'POST',
      '/v1/companies/$companyId/performance-cycles/$cycleId/$action',
      token: token,
      headers: {
        'if-match': version.toString(),
        'x-operation-id': operationId,
      },
      body: const {},
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String token,
    Map<String, String> headers = const {},
    Map<String, String>? query,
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
