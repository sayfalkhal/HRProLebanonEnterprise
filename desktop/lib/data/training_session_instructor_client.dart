import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class SessionInstructorRecord {
  const SessionInstructorRecord({
    required this.id,
    required this.providerId,
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    required this.status,
    required this.version,
  });

  final String id;
  final String? providerId;
  final String nameAr;
  final String nameEn;
  final String nameFr;
  final String status;
  final int version;

  String name(String locale) => switch (locale) {
    'ar' => nameAr,
    'fr' => nameFr,
    _ => nameEn,
  };

  factory SessionInstructorRecord.fromJson(Map<String, dynamic> json) =>
      SessionInstructorRecord(
        id: json['id'] as String,
        providerId: json['provider_id'] as String?,
        nameAr: json['name_ar'] as String,
        nameEn: json['name_en'] as String,
        nameFr: json['name_fr'] as String,
        status: json['status'] as String,
        version: json['version'] as int,
      );
}

class SessionInstructorCapabilities {
  const SessionInstructorCapabilities({
    required this.canRead,
    required this.canManage,
    required this.canReview,
  });

  final bool canRead;
  final bool canManage;
  final bool canReview;

  factory SessionInstructorCapabilities.fromJson(Map<String, dynamic> json) =>
      SessionInstructorCapabilities(
        canRead: json['can_read'] == true,
        canManage: json['can_manage'] == true,
        canReview: json['can_review'] == true,
      );
}

class SessionInstructorRoster {
  const SessionInstructorRoster({
    required this.instructors,
    required this.capabilities,
  });

  final List<SessionInstructorRecord> instructors;
  final SessionInstructorCapabilities capabilities;
}

class SessionInstructorAssignment {
  const SessionInstructorAssignment({
    required this.sessionId,
    required this.instructorId,
    required this.sessionVersion,
  });

  final String sessionId;
  final String instructorId;
  final int sessionVersion;
}

/// Narrow client for the session assignment endpoints. It intentionally does
/// not add a second public API surface to [HostClient].
class TrainingSessionInstructorClient {
  const TrainingSessionInstructorClient(this.host);

  final HostClient host;

  Future<SessionInstructorRoster> list(
    String token,
    String companyId,
    String sessionId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/training/sessions/$sessionId/instructors',
      token: token,
    );
    return SessionInstructorRoster(
      instructors: (body['instructors'] as List)
          .map(
            (row) => SessionInstructorRecord.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList(),
      capabilities: SessionInstructorCapabilities.fromJson(
        Map<String, dynamic>.from(body['capabilities'] as Map),
      ),
    );
  }

  Future<List<SessionInstructorRecord>> activeCatalog(
    String token,
    String companyId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/training/instructors',
      token: token,
    );
    return (body['instructors'] as List)
        .map(
          (row) => SessionInstructorRecord.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .where((instructor) => instructor.status == 'active')
        .toList();
  }

  Future<SessionInstructorAssignment> assign(
    String token,
    String companyId,
    String sessionId,
    String instructorId,
    String operationId,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$companyId/training/sessions/$sessionId/instructors',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {'instructor_id': instructorId},
    );
    final assignment = Map<String, dynamic>.from(body['assignment'] as Map);
    return SessionInstructorAssignment(
      sessionId: assignment['session_id'] as String,
      instructorId: assignment['instructor_id'] as String,
      sessionVersion: assignment['session_version'] as int,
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
      ..followRedirects = false;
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
      if (response.statusCode == 409) {
        String? code;
        try {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          if (decoded case {'error': final String value}) code = value;
        } on FormatException {
          // Keep legacy conflict responses generic.
        }
        throw HostError(ApiFailure.conflict, code: code);
      }
      if (response.statusCode == 429) {
        throw const HostError(ApiFailure.rateLimited);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const HostError(ApiFailure.unavailable);
      }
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
