import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'host_client.dart';

enum IdentityBindingFailure {
  unauthorized,
  reauthenticationRequired,
  forbidden,
  targetUnavailable,
  conflict,
  invalid,
  unavailable,
}

class IdentityBindingError implements Exception {
  const IdentityBindingError(this.reason);
  final IdentityBindingFailure reason;
}

class EmployeeIdentityBinding {
  const EmployeeIdentityBinding({
    required this.id,
    required this.employeeId,
    required this.userId,
    required this.status,
    required this.version,
    required this.createdAt,
    this.revokedAt,
  });

  final String id;
  final String employeeId;
  final String userId;
  final String status;
  final int version;
  final String createdAt;
  final String? revokedAt;

  factory EmployeeIdentityBinding.fromJson(Map<String, dynamic> json) =>
      EmployeeIdentityBinding(
        id: json['id'] as String,
        employeeId: json['employee_id'] as String,
        userId: json['user_id'] as String,
        status: json['status'] as String,
        version: json['version'] as int,
        createdAt: json['created_at'] as String,
        revokedAt: json['revoked_at'] as String?,
      );
}

/// Manager-only binding routes. Password values are passed directly into one
/// request body and are never retained by this client or used in an operation ID.
class EmployeeIdentityBindingClient {
  const EmployeeIdentityBindingClient(this.host);

  final HostClient host;

  Future<List<EmployeeIdentityBinding>> list(
    String token,
    String companyId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$companyId/identity-bindings',
      token: token,
    );
    final rows = body['bindings'];
    if (rows is! List) throw const FormatException('Invalid identity binding list.');
    return rows
        .map((row) => EmployeeIdentityBinding.fromJson(
              Map<String, dynamic>.from(row as Map),
            ))
        .toList();
  }

  Future<void> bind({
    required String token,
    required String companyId,
    required String employeeId,
    required String userId,
    required String password,
    required String operationId,
  }) async {
    final body = await _request(
      'PUT',
      '/v1/companies/$companyId/employees/$employeeId/identity-binding',
      token: token,
      headers: {
        'if-match': '1',
        'x-operation-id': operationId,
      },
      body: {'user_id': userId, 'password': password},
    );
    // The create route intentionally returns a minimal mutation receipt; the
    // list route is the source for the full row, including created_at.
    if (body['id'] is! String ||
        body['employee_id'] is! String ||
        body['user_id'] is! String ||
        body['status'] != 'active' ||
        body['version'] != 1) {
      throw const FormatException('Invalid identity binding receipt.');
    }
  }

  Future<void> revoke({
    required String token,
    required String companyId,
    required EmployeeIdentityBinding binding,
    required String password,
    required String operationId,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/identity-bindings/${binding.id}/revoke',
      token: token,
      headers: {
        'if-match': '${binding.version}',
        'x-operation-id': operationId,
      },
      body: {'password': password},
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
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final errorCode = _errorCode(response.bodyBytes);
        final failure = switch (response.statusCode) {
          401 when errorCode == 'reauthentication_required' =>
            IdentityBindingFailure.reauthenticationRequired,
          401 => IdentityBindingFailure.unauthorized,
          403 => IdentityBindingFailure.forbidden,
          404 => IdentityBindingFailure.targetUnavailable,
          409 || 412 => IdentityBindingFailure.conflict,
          400 => IdentityBindingFailure.invalid,
          _ => IdentityBindingFailure.unavailable,
        };
        throw IdentityBindingError(failure);
      }
      if (response.bodyBytes.isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected an identity binding object.');
      }
      return decoded;
    } on IdentityBindingError {
      rethrow;
    } on TimeoutException {
      throw const IdentityBindingError(IdentityBindingFailure.unavailable);
    } on SocketException {
      throw const IdentityBindingError(IdentityBindingFailure.unavailable);
    } on http.ClientException {
      throw const IdentityBindingError(IdentityBindingFailure.unavailable);
    }
  }

  String? _errorCode(List<int> bytes) {
    try {
      final value = jsonDecode(utf8.decode(bytes));
      return value is Map<String, dynamic> && value['error'] is String
          ? value['error'] as String
          : null;
    } on FormatException {
      return null;
    }
  }
}

bool isIdentityUuid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value.trim());
