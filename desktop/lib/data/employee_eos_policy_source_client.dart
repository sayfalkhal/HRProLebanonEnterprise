import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class EmployeeEosPolicySource {
  const EmployeeEosPolicySource({
    required this.id,
    required this.version,
    required this.title,
    required this.jurisdictionReference,
    required this.sourceReference,
    required this.sourcePublishedOn,
    required this.effectiveFrom,
    required this.effectiveTo,
    required this.contentSha256,
    required this.verificationStatus,
    required this.createdBy,
    required this.createdAt,
  });

  final String id;
  final int version;
  final String title;
  final String jurisdictionReference;
  final String sourceReference;
  final String? sourcePublishedOn;
  final String effectiveFrom;
  final String? effectiveTo;
  final String? contentSha256;
  final String verificationStatus;
  final String createdBy;
  final String createdAt;

  factory EmployeeEosPolicySource.fromJson(Map<String, dynamic> json) =>
      EmployeeEosPolicySource(
        id: json['id'] as String,
        version: json['source_version'] as int,
        title: json['source_title'] as String,
        jurisdictionReference: json['jurisdiction_reference'] as String,
        sourceReference: json['source_reference'] as String,
        sourcePublishedOn: json['source_published_on'] as String?,
        effectiveFrom: json['effective_from'] as String,
        effectiveTo: json['effective_to'] as String?,
        contentSha256: json['content_sha256'] as String?,
        verificationStatus: json['verification_status'] as String,
        createdBy: json['created_by'] as String,
        createdAt: json['created_at'] as String,
      );
}

class EmployeeEosPolicySourceReceipt {
  const EmployeeEosPolicySourceReceipt({
    required this.id,
    required this.version,
    required this.verificationStatus,
    required this.createdBy,
    required this.createdAt,
  });

  final String id;
  final int version;
  final String verificationStatus;
  final String createdBy;
  final String createdAt;

  factory EmployeeEosPolicySourceReceipt.fromJson(
    Map<String, dynamic> json,
  ) => EmployeeEosPolicySourceReceipt(
    id: json['id'] as String,
    version: json['source_version'] as int,
    verificationStatus: json['verification_status'] as String,
    createdBy: json['created_by'] as String,
    createdAt: json['created_at'] as String,
  );
}

class EmployeeEosPolicySourceClient {
  const EmployeeEosPolicySourceClient(this.host);

  final HostClient host;

  Future<List<EmployeeEosPolicySource>> list(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/eos/policy-sources',
      token: token,
    );
    return (body['sources'] as List)
        .map(
          (row) => EmployeeEosPolicySource.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  Future<EmployeeEosPolicySourceReceipt> append(
    String token,
    String company,
    String operationId,
    Map<String, Object?> source,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/eos/policy-sources',
      token: token,
      headers: {'x-operation-id': operationId},
      body: source,
    );
    return EmployeeEosPolicySourceReceipt.fromJson(
      Map<String, dynamic>.from(body['source'] as Map),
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
