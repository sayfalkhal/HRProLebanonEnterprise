import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class EmployeeOnboardingClient {
  const EmployeeOnboardingClient(this.host);

  final HostClient host;

  Future<List<Map<String, dynamic>>> listTemplates(
    String token,
    String companyId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/onboarding/templates',
      token: token,
    );
    final templates = body['templates'];
    if (templates is! List) {
      throw const FormatException('Expected onboarding templates.');
    }
    return templates
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> listOnboardings(
    String token,
    String companyId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/onboardings',
      token: token,
    );
    final onboardings = body['onboardings'];
    if (onboardings is! List) {
      throw const FormatException('Expected onboarding records.');
    }
    return onboardings
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> listDirectory(
    String token,
    String companyId,
  ) => _request(
    'GET',
    '/v1/companies/$companyId/employees',
    token: token,
  );

  Future<Map<String, dynamic>> createTemplate({
    required String token,
    required String companyId,
    required String operationId,
    required String name,
    required String? branchId,
    required List<Map<String, dynamic>> steps,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$companyId/onboarding/templates',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {'name': name, 'branch_id': branchId, 'steps': steps},
    );
    return Map<String, dynamic>.from(body['template'] as Map);
  }

  Future<Map<String, dynamic>> updateTemplate({
    required String token,
    required String companyId,
    required String templateId,
    required String operationId,
    required int expectedVersion,
    required String name,
    required String? branchId,
    required List<Map<String, dynamic>> steps,
  }) async {
    final body = await _request(
      'PUT',
      '/v1/companies/$companyId/onboarding/templates/$templateId',
      token: token,
      headers: {
        'x-operation-id': operationId,
        'if-match': '$expectedVersion',
      },
      body: {'name': name, 'branch_id': branchId, 'steps': steps},
    );
    return Map<String, dynamic>.from(body['template'] as Map);
  }

  Future<Map<String, dynamic>> archiveTemplate({
    required String token,
    required String companyId,
    required String templateId,
    required String operationId,
    required int expectedVersion,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$companyId/onboarding/templates/$templateId/archive',
      token: token,
      headers: {
        'x-operation-id': operationId,
        'if-match': '$expectedVersion',
      },
    );
    return Map<String, dynamic>.from(body['template'] as Map);
  }

  Future<Map<String, dynamic>> startForEmployee({
    required String token,
    required String companyId,
    required String employeeId,
    required String operationId,
    required String templateId,
    required int employeeVersion,
    required int templateVersion,
    required List<String> responsibleEmployeeIds,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$companyId/employees/$employeeId/onboarding',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {
        'template_id': templateId,
        'employee_version': employeeVersion,
        'template_version': templateVersion,
        'responsible_employee_ids': responsibleEmployeeIds,
      },
    );
    return Map<String, dynamic>.from(body['onboarding'] as Map);
  }

  Future<Map<String, dynamic>> transitionTask({
    required String token,
    required String companyId,
    required String onboardingId,
    required String taskId,
    required String operationId,
    required int expectedVersion,
    required String status,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$companyId/onboardings/$onboardingId/tasks/$taskId/status',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {'expected_version': expectedVersion, 'status': status},
    );
    return Map<String, dynamic>.from(body['task'] as Map);
  }

  Future<Map<String, dynamic>> completeOnboarding({
    required String token,
    required String companyId,
    required String onboardingId,
    required String operationId,
    required int expectedVersion,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$companyId/onboardings/$onboardingId/complete',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {'expected_version': expectedVersion},
    );
    return Map<String, dynamic>.from(body['onboarding'] as Map);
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
          // Keep malformed conflict bodies generic.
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

String newEmployeeOnboardingOperationId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final value = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
      '${value.substring(12, 16)}-${value.substring(16, 20)}-'
      '${value.substring(20)}';
}
