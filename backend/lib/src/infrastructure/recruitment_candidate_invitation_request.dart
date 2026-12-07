import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

import '../data/recruitment_candidate_invitations.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class RecruitmentCandidateInvitationRequest {
  RecruitmentCandidateInvitationRequest(this.store, this.invitations);

  final Store store;
  final RecruitmentCandidateInvitations invitations;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/recruitment/requests'
    '/($directoryUuid)/invitations'
    '(?:/($directoryUuid)/(revoke|reissue))?$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final requestId = match.group(2)!.toLowerCase();
    final invitation = match.group(3)?.toLowerCase();
    final action = match.group(4)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }

    try {
      _noQuery(request);
      if (invitation == null && action == null && request.method == 'GET') {
        jsonReply(request.response, 200, await invitations.list(
          actor: actor, company: company, request: requestId,
        ));
        return true;
      }
      if (invitation == null && action == null && request.method == 'POST') {
        final fields = _fields(await _body(request));
        final operation = operationId(request);
        final secret = _secret();
        var replay = false;
        final record = await invitations.issue(
          actor: actor,
          company: company,
          request: requestId,
          reservation: fields['reservation_id'] as String,
          seatOrdinal: fields['seat_ordinal'] as int,
          operation: operation,
          tokenDigest: _digest(secret),
          expiresAt: fields['expires_at'] as String?,
          onReplay: () => replay = true,
        );
        final payload = <String, dynamic>{...record};
        if (replay) {
          payload['token_available'] = false;
        } else {
          payload['token'] = secret;
          payload['token_available'] = true;
        }
        jsonReply(request.response, replay ? 200 : 201, payload);
        return true;
      }
      if (invitation != null && action != null && request.method == 'POST') {
        await _emptyBody(request);
        final version = expectedVersion(request);
        final operation = operationId(request);
        if (action == 'revoke') {
          jsonReply(request.response, 200, await invitations.revoke(
            actor: actor,
            company: company,
            request: requestId,
            invitation: invitation,
            version: version,
            operation: operation,
          ));
          return true;
        }
        var replay = false;
        final secret = _secret();
        final record = await invitations.reissue(
          actor: actor,
          company: company,
          request: requestId,
          invitation: invitation,
          version: version,
          operation: operation,
          tokenDigest: _digest(secret),
          onReplay: () => replay = true,
        );
        final payload = <String, dynamic>{...record};
        if (replay) {
          payload['token_available'] = false;
        } else {
          payload['token'] = secret;
          payload['token_available'] = true;
        }
        jsonReply(request.response, replay ? 200 : 201, payload);
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'candidate_invitation_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_candidate_invitation'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'candidate_invitation_conflict'});
        case '23503' || '23514' || '22P02' || '22007' || '22023' || '22003':
          jsonReply(request.response, 400, {'error': 'invalid_candidate_invitation'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _fields(Map<String, dynamic> body) {
    const allowed = {'reservation_id','seat_ordinal','expires_at'};
    if (body.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unexpected invitation field.');
    }
    final reservation = body['reservation_id'];
    if (reservation is! String ||
        !RegExp('^$directoryUuid$',caseSensitive: false).hasMatch(reservation)) {
      throw const FormatException('Invalid reservation ID.');
    }
    final seat = body['seat_ordinal'];
    if (seat is! int || seat < 1 || seat > 2147483647) {
      throw const FormatException('Invalid seat ordinal.');
    }
    final rawExpiry = body['expires_at'];
    String? expiry;
    if (rawExpiry != null) {
      if (rawExpiry is! String ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$')
              .hasMatch(rawExpiry)) {
        throw const FormatException('Expiry must be an ISO timestamp with timezone.');
      }
      final parsed = DateTime.tryParse(rawExpiry)?.toUtc();
      if (parsed == null || !parsed.isAfter(DateTime.now().toUtc())) {
        throw const FormatException('Expiry must be in the future.');
      }
      expiry = parsed.toIso8601String();
    }
    return {
      'reservation_id': reservation.toLowerCase(),
      'seat_ordinal': seat,
      'expires_at': expiry,
    };
  }

  String _secret() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  String _digest(String secret) => sha256.convert(utf8.encode(secret)).toString();

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Invitation request is too large.');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invitation object is required.');
    }
    return value;
  }

  Future<void> _emptyBody(HttpRequest request) async {
    var hasBytes = false;
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (chunk.isNotEmpty) hasBytes = true;
    });
    if (hasBytes) throw const FormatException('Body must be empty.');
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query unsupported.');
  }
}
