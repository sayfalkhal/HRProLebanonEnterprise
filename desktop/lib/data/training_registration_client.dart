import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';

enum TrainingRegistrationStatus {
  invited,
  registered,
  confirmed,
  cancelled,
  waitlisted,
}

class TrainingRegistrationRecord {
  const TrainingRegistrationRecord({
    required this.id,
    required this.sessionId,
    required this.employeeId,
    required this.branchIdAtRegistration,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String sessionId;
  final String employeeId;
  final String? branchIdAtRegistration;
  final TrainingRegistrationStatus status;
  final int version;
  final String createdAt;
  final String updatedAt;

  factory TrainingRegistrationRecord.fromJson(Map<String, dynamic> row) =>
      TrainingRegistrationRecord(
        id: row['id'] as String,
        sessionId: row['session_id'] as String,
        employeeId: row['employee_id'] as String,
        branchIdAtRegistration: row['branch_id_at_registration'] as String?,
        status: TrainingRegistrationStatus.values.byName(row['status'] as String),
        version: row['version'] as int,
        createdAt: row['created_at'] as String,
        updatedAt: row['updated_at'] as String,
      );
}

class TrainingRegistrationCapabilities {
  const TrainingRegistrationCapabilities({
    required this.canEnroll,
    required this.canRecordAttendance,
    required this.canReview,
  });

  final bool canEnroll;
  final bool canRecordAttendance;
  final bool canReview;

  factory TrainingRegistrationCapabilities.fromJson(Map<String, dynamic> row) =>
      TrainingRegistrationCapabilities(
        canEnroll: row['can_enroll'] == true,
        canRecordAttendance: row['can_record_attendance'] == true,
        canReview: row['can_review'] == true,
      );
}

class TrainingRegistrationResult {
  const TrainingRegistrationResult({
    required this.registrations,
    required this.capabilities,
  });

  final List<TrainingRegistrationRecord> registrations;
  final TrainingRegistrationCapabilities capabilities;
}

class TrainingRegistrationClient {
  const TrainingRegistrationClient(this.host);

  final HostClient host;

  Future<TrainingRegistrationResult> list(
    String token,
    String companyId,
    String sessionId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/training/sessions/$sessionId/registrations',
      token: token,
    );
    return TrainingRegistrationResult(
      registrations: (body['registrations'] as List)
          .map((row) => TrainingRegistrationRecord.fromJson(
                Map<String, dynamic>.from(row as Map),
              ))
          .toList(),
      capabilities: TrainingRegistrationCapabilities.fromJson(
        Map<String, dynamic>.from(body['capabilities'] as Map),
      ),
    );
  }

  Future<void> create(
    String token,
    String companyId,
    String sessionId, {
    required String operationId,
    required String employeeId,
    required TrainingRegistrationStatus status,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/training/sessions/$sessionId/registrations',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {'employee_id': employeeId, 'status': status.name},
    );
  }

  Future<void> updateStatus(
    String token,
    String companyId,
    String registrationId, {
    required int version,
    required String operationId,
    required TrainingRegistrationStatus status,
  }) async {
    await _request(
      'PATCH',
      '/v1/companies/$companyId/training/registrations/$registrationId',
      token: token,
      headers: {
        'if-match': '$version',
        'x-operation-id': operationId,
      },
      body: {'status': status.name},
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String token,
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final request = http.Request(method, host.base.replace(path: path))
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
