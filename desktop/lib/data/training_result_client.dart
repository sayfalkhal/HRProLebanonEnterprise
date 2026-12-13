import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';

enum TrainingAttendanceStatus { not_recorded, present, absent, excused }

enum TrainingCompletionStatus { pending, completed, not_completed }

enum TrainingFollowUpStatus { not_required, open, completed, cancelled }

enum TrainingReviewStatus { pending, approved, rejected }

class TrainingResultRecord {
  const TrainingResultRecord({
    required this.id,
    required this.sessionId,
    required this.employeeId,
    required this.registrationId,
    required this.attendanceStatus,
    required this.completionStatus,
    required this.result,
    required this.certificateDocumentId,
    required this.certificateExpiresOn,
    required this.followUp,
    required this.followUpDueOn,
    required this.followUpStatus,
    required this.reviewStatus,
    required this.version,
    required this.createdBy,
    required this.lastChangedBy,
    required this.reviewedBy,
    required this.reviewedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String sessionId;
  final String employeeId;
  final String registrationId;
  final TrainingAttendanceStatus attendanceStatus;
  final TrainingCompletionStatus completionStatus;
  final Map<String, dynamic>? result;
  final String? certificateDocumentId;
  final String? certificateExpiresOn;
  final Map<String, dynamic>? followUp;
  final String? followUpDueOn;
  final TrainingFollowUpStatus followUpStatus;
  final TrainingReviewStatus reviewStatus;
  final int version;
  final String createdBy;
  final String lastChangedBy;
  final String? reviewedBy;
  final String? reviewedAt;
  final String createdAt;
  final String updatedAt;

  factory TrainingResultRecord.fromJson(Map<String, dynamic> row) =>
      TrainingResultRecord(
        id: row['id'] as String,
        sessionId: row['session_id'] as String,
        employeeId: row['employee_id'] as String,
        registrationId: row['registration_id'] as String,
        attendanceStatus: TrainingAttendanceStatus.values.byName(
          row['attendance_status'] as String,
        ),
        completionStatus: TrainingCompletionStatus.values.byName(
          row['completion_status'] as String,
        ),
        result: row['result'] == null
            ? null
            : Map<String, dynamic>.from(row['result'] as Map),
        certificateDocumentId: row['certificate_document_id'] as String?,
        certificateExpiresOn: row['certificate_expires_on'] as String?,
        followUp: row['follow_up'] == null
            ? null
            : Map<String, dynamic>.from(row['follow_up'] as Map),
        followUpDueOn: row['follow_up_due_on'] as String?,
        followUpStatus: TrainingFollowUpStatus.values.byName(
          row['follow_up_status'] as String,
        ),
        reviewStatus: TrainingReviewStatus.values.byName(
          row['review_status'] as String,
        ),
        version: row['version'] as int,
        createdBy: row['created_by'] as String,
        lastChangedBy: row['last_changed_by'] as String,
        reviewedBy: row['reviewed_by'] as String?,
        reviewedAt: row['reviewed_at'] as String?,
        createdAt: row['created_at'] as String,
        updatedAt: row['updated_at'] as String,
      );
}

class TrainingResultCapabilities {
  const TrainingResultCapabilities({
    required this.canRecordAttendance,
    required this.canReview,
  });

  final bool canRecordAttendance;
  final bool canReview;

  factory TrainingResultCapabilities.fromJson(Map<String, dynamic> row) =>
      TrainingResultCapabilities(
        canRecordAttendance: row['can_record_attendance'] == true,
        canReview: row['can_review'] == true,
      );
}

class TrainingResultsResult {
  const TrainingResultsResult({
    required this.results,
    required this.capabilities,
  });

  final List<TrainingResultRecord> results;
  final TrainingResultCapabilities capabilities;
}

class TrainingResultClient {
  const TrainingResultClient(this.host);

  final HostClient host;

  Future<TrainingResultsResult> list(
    String token,
    String companyId,
    String sessionId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/training/sessions/$sessionId/results',
      token: token,
    );
    return TrainingResultsResult(
      results: (body['results'] as List)
          .map(
            (row) => TrainingResultRecord.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList(),
      capabilities: TrainingResultCapabilities.fromJson(
        Map<String, dynamic>.from(body['capabilities'] as Map),
      ),
    );
  }

  Future<void> create(
    String token,
    String companyId,
    String sessionId,
    String registrationId, {
    required String operationId,
    required TrainingAttendanceStatus attendanceStatus,
    required TrainingCompletionStatus completionStatus,
    required Map<String, dynamic>? result,
    required String? certificateDocumentId,
    required String? certificateExpiresOn,
    required Map<String, dynamic>? followUp,
    required String? followUpDueOn,
    required TrainingFollowUpStatus followUpStatus,
  }) async {
    // Sensitive strings are sent as plaintext over authenticated TLS; the server
    // applies FieldCipher for storage and returns decrypted values by scope.
    await _request(
      'POST',
      '/v1/companies/$companyId/training/registrations/$registrationId/result',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {
        'attendance_status': attendanceStatus.name,
        'completion_status': completionStatus.name,
        'result': result,
        'certificate_document_id': certificateDocumentId,
        'certificate_expires_on': certificateExpiresOn,
        'follow_up': followUp,
        'follow_up_due_on': followUpDueOn,
        'follow_up_status': followUpStatus.name,
      },
    );
  }

  Future<void> updateAttendance(
    String token,
    String companyId,
    String resultId, {
    required int version,
    required String operationId,
    required TrainingAttendanceStatus attendanceStatus,
    required TrainingCompletionStatus completionStatus,
    required Map<String, dynamic>? result,
    required String? certificateDocumentId,
    required String? certificateExpiresOn,
  }) async {
    // The API encrypts result/follow_up with FieldCipher; do not send ciphertext.
    await _request(
      'PATCH',
      '/v1/companies/$companyId/training/results/$resultId/attendance',
      token: token,
      headers: _mutationHeaders(version, operationId),
      body: {
        'attendance_status': attendanceStatus.name,
        'completion_status': completionStatus.name,
        'result': result,
        'certificate_document_id': certificateDocumentId,
        'certificate_expires_on': certificateExpiresOn,
      },
    );
  }

  Future<void> updateFollowUp(
    String token,
    String companyId,
    String resultId, {
    required int version,
    required String operationId,
    required Map<String, dynamic>? followUp,
    required String? followUpDueOn,
    required TrainingFollowUpStatus followUpStatus,
  }) async {
    // Follow-up text remains plaintext on the wire and is encrypted server-side.
    await _request(
      'PATCH',
      '/v1/companies/$companyId/training/results/$resultId/follow-up',
      token: token,
      headers: _mutationHeaders(version, operationId),
      body: {
        'follow_up': followUp,
        'follow_up_due_on': followUpDueOn,
        'follow_up_status': followUpStatus.name,
      },
    );
  }

  Future<void> review(
    String token,
    String companyId,
    String resultId, {
    required int version,
    required String operationId,
    required TrainingReviewStatus status,
  }) async {
    if (status == TrainingReviewStatus.pending) {
      throw ArgumentError.value(status, 'status', 'Review must approve or reject');
    }
    await _request(
      'PATCH',
      '/v1/companies/$companyId/training/results/$resultId/review',
      token: token,
      headers: _mutationHeaders(version, operationId),
      body: {'status': status.name},
    );
  }

  Map<String, String> _mutationHeaders(int version, String operationId) => {
    'if-match': '$version',
    'x-operation-id': operationId,
  };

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
