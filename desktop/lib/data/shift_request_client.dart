import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class MyShiftRequestRecord {
  const MyShiftRequestRecord({
    required this.id,
    required this.kind,
    required this.effectiveOn,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
    this.peerEmployeeNo,
    this.peerDecision,
    this.peerReason,
    this.change,
  });

  final String id;
  final String kind;
  final String effectiveOn;
  final String status;
  final int version;
  final String createdAt;
  final String updatedAt;
  final String? peerEmployeeNo;
  final String? peerDecision;
  final String? peerReason;
  final Map<String, dynamic>? change;

  factory MyShiftRequestRecord.fromJson(Map<String, dynamic> json) =>
      MyShiftRequestRecord(
        id: json['id'] as String,
        kind: json['kind'] as String,
        effectiveOn: json['effective_on'] as String,
        status: json['status'] as String,
        version: json['version'] as int,
        createdAt: json['created_at'] as String,
        updatedAt: json['updated_at'] as String,
        peerEmployeeNo: json['peer_employee_no'] as String?,
        peerDecision: json['peer_decision'] as String?,
        peerReason: json['peer_reason'] as String?,
        change: json['change'] is Map
            ? Map<String, dynamic>.from(json['change'] as Map)
            : null,
      );
}

class ShiftSwapInvitationRecord {
  const ShiftSwapInvitationRecord({
    required this.id,
    required this.effectiveOn,
    required this.requesterEmployeeNo,
    required this.status,
    required this.version,
    required this.createdAt,
  });

  final String id;
  final String effectiveOn;
  final String requesterEmployeeNo;
  final String status;
  final int version;
  final String createdAt;

  factory ShiftSwapInvitationRecord.fromJson(Map<String, dynamic> json) =>
      ShiftSwapInvitationRecord(
        id: json['id'] as String,
        effectiveOn: json['effective_on'] as String,
        requesterEmployeeNo: json['requester_employee_no'] as String,
        status: json['status'] as String,
        version: json['version'] as int,
        createdAt: json['created_at'] as String,
      );
}

class ShiftRequestSnapshot {
  const ShiftRequestSnapshot({
    required this.requests,
    required this.invitations,
  });

  final List<MyShiftRequestRecord> requests;
  final List<ShiftSwapInvitationRecord> invitations;
}

abstract interface class ShiftRequestClient {
  Future<ShiftRequestSnapshot> load(String token, String companyId);

  Future<void> createSelfChange(
    String token,
    String companyId, {
    required String effectiveOn,
    required Map<String, Object?> change,
    required String operationId,
  });

  Future<void> createSwap(
    String token,
    String companyId, {
    required String effectiveOn,
    required String peerEmployeeId,
    required String operationId,
  });

  Future<void> respondToInvitation(
    String token,
    String companyId,
    ShiftSwapInvitationRecord invitation, {
    required bool accept,
    String? reason,
    required String operationId,
  });

  Future<void> withdraw(
    String token,
    String companyId,
    MyShiftRequestRecord request, {
    required String operationId,
  });
}

/// F25 self-service client. Requester identity and branch scope are always
/// resolved by the server from the active F49 account binding.
class HostShiftRequestClient implements ShiftRequestClient {
  const HostShiftRequestClient(this.host);

  final HostClient host;

  @override
  Future<ShiftRequestSnapshot> load(String token, String companyId) async {
    final bodies = await Future.wait([
      _request(
        'GET',
        '/v1/companies/$companyId/my-shift-requests',
        token: token,
      ),
      _request(
        'GET',
        '/v1/companies/$companyId/shift-swap-invitations',
        token: token,
      ),
    ]);
    final requests = bodies[0]['requests'];
    final invitations = bodies[1]['invitations'];
    if (requests is! List || invitations is! List) {
      throw const FormatException('Invalid shift request response.');
    }
    return ShiftRequestSnapshot(
      requests: requests
          .map((row) => MyShiftRequestRecord.fromJson(
                Map<String, dynamic>.from(row as Map),
              ))
          .toList(),
      invitations: invitations
          .map((row) => ShiftSwapInvitationRecord.fromJson(
                Map<String, dynamic>.from(row as Map),
              ))
          .toList(),
    );
  }

  @override
  Future<void> createSelfChange(
    String token,
    String companyId, {
    required String effectiveOn,
    required Map<String, Object?> change,
    required String operationId,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/shift-requests',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {
        'kind': 'self_change',
        'effective_on': effectiveOn,
        'change': change,
      },
    );
  }

  @override
  Future<void> createSwap(
    String token,
    String companyId, {
    required String effectiveOn,
    required String peerEmployeeId,
    required String operationId,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/shift-requests',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {
        'kind': 'swap',
        'effective_on': effectiveOn,
        'peer_employee_id': peerEmployeeId,
      },
    );
  }

  @override
  Future<void> respondToInvitation(
    String token,
    String companyId,
    ShiftSwapInvitationRecord invitation, {
    required bool accept,
    String? reason,
    required String operationId,
  }) async {
    final body = accept
        ? const <String, Object?>{'decision': 'accepted'}
        : <String, Object?>{'decision': 'rejected', 'reason': reason};
    await _request(
      'POST',
      '/v1/companies/$companyId/shift-requests/${invitation.id}/peer-response',
      token: token,
      headers: {
        'if-match': '${invitation.version}',
        'x-operation-id': operationId,
      },
      body: body,
    );
  }

  @override
  Future<void> withdraw(
    String token,
    String companyId,
    MyShiftRequestRecord request, {
    required String operationId,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/my-shift-requests/${request.id}/withdraw',
      token: token,
      headers: {
        'if-match': '${request.version}',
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
    Object? body,
  }) async {
    final request = http.Request(
      method,
      host.base.replace(path: path),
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
