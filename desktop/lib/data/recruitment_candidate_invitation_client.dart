import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';
import 'branch_record.dart';

class CandidateInvitation {
  const CandidateInvitation({
    required this.id,
    required this.requestId,
    required this.reservationId,
    required this.seatOrdinal,
    required this.status,
    required this.expiresAt,
    required this.version,
    required this.createdAt,
    this.revokedAt,
    this.consumedAt,
    this.replacementInvitationId,
  });

  final String id;
  final String requestId;
  final String reservationId;
  final int seatOrdinal;
  final String status;
  final String expiresAt;
  final int version;
  final String createdAt;
  final String? revokedAt;
  final String? consumedAt;
  final String? replacementInvitationId;

  factory CandidateInvitation.fromJson(Map<String, dynamic> json) =>
      CandidateInvitation(
        id: json['invitation_id'] as String? ?? json['id'] as String,
        requestId: json['request_id'] as String,
        reservationId: json['reservation_id'] as String,
        seatOrdinal: json['seat_ordinal'] as int,
        status: json['status'] as String? ?? 'unknown',
        expiresAt: json['expires_at'] as String? ?? '',
        version: json['version'] as int? ?? 0,
        createdAt: json['created_at'] as String? ?? '',
        revokedAt: json['revoked_at'] as String?,
        consumedAt: json['consumed_at'] as String?,
        replacementInvitationId: json['replacement_invitation_id'] as String?,
      );
}

class CandidateInvitationMutation {
  const CandidateInvitationMutation({required this.invitation, this.oneTimeToken});
  final CandidateInvitation invitation;
  final String? oneTimeToken;
}

class CandidateInvitationList {
  const CandidateInvitationList({
    required this.items,
    required this.capabilities,
  });

  final List<CandidateInvitation> items;
  final Map<String, dynamic> capabilities;

  factory CandidateInvitationList.fromJson(Map<String, dynamic> json) =>
      CandidateInvitationList(
        items: (json['items'] as List? ?? const [])
            .map((row) => CandidateInvitation.fromJson(
                  Map<String, dynamic>.from(row as Map),
                ))
            .toList(),
        capabilities: json['capabilities'] is Map
            ? Map<String, dynamic>.from(json['capabilities'] as Map)
            : const {},
      );
}

/// Client for the scoped internal invitation endpoints.
///
/// Returns a newly-created raw token only for the one-time authorized HR
/// receipt. The caller must not persist, log, copy, or reuse it after display.
class RecruitmentCandidateInvitationClient {
  const RecruitmentCandidateInvitationClient(this.host);

  final HostClient host;

  String _path(String company, String request, [String? suffix]) =>
      '/v1/companies/$company/recruitment/requests/$request/invitations'
      '${suffix ?? ''}';

  Future<CandidateInvitationList> list({
    required String token,
    required String company,
    required String request,
  }) async =>
      CandidateInvitationList.fromJson(
        await _request('GET', _path(company, request), token: token),
      );

  Future<CandidateInvitationMutation> issue({
    required String token,
    required String company,
    required String request,
    required String reservationId,
    required int seatOrdinal,
  }) async {
    final result = await _request(
      'POST',
      _path(company, request),
      token: token,
      operationId: newOperationId(),
      body: {
        'reservation_id': reservationId,
        'seat_ordinal': seatOrdinal,
      },
    );
    // Keep the newly-created one-time secret only in this return value. The
    // caller may show it once to an authorized HR manager; never log or persist.
    return CandidateInvitationMutation(
      invitation: CandidateInvitation.fromJson(result),
      oneTimeToken: result['token_available'] == true && result['token'] is String
          ? result['token'] as String
          : null,
    );
  }

  Future<CandidateInvitation> revoke({
    required String token,
    required String company,
    required String request,
    required CandidateInvitation invitation,
  }) async =>
      CandidateInvitation.fromJson(await _request(
        'POST',
        _path(company, request, '/${invitation.id}/revoke'),
        token: token,
        operationId: newOperationId(),
        version: invitation.version,
      ));

  Future<CandidateInvitationMutation> reissue({
    required String token,
    required String company,
    required String request,
    required CandidateInvitation invitation,
  }) async {
    final result = await _request(
      'POST',
      _path(company, request, '/${invitation.id}/reissue'),
      token: token,
      operationId: newOperationId(),
      version: invitation.version,
    );
    // Keep a replacement secret transiently for the authorized one-time receipt.
    return CandidateInvitationMutation(
      invitation: CandidateInvitation.fromJson(result),
      oneTimeToken: result['token_available'] == true && result['token'] is String
          ? result['token'] as String
          : null,
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String token,
    String? operationId,
    int? version,
    Object? body,
  }) async {
    final request = http.Request(method, host.base.replace(path: path))
      ..followRedirects = false;
    request.headers.addAll({
      'accept': 'application/json',
      'authorization': 'Bearer $token',
      if (operationId != null) 'x-operation-id': operationId,
      if (version != null) 'if-match': '$version',
      if (body != null) 'content-type': 'application/json',
    });
    if (body != null) request.body = jsonEncode(body);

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
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid invitation response.');
      }
      return decoded;
    } on HostError {
      rethrow;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const HostError(ApiFailure.unavailable);
    }
  }
}
