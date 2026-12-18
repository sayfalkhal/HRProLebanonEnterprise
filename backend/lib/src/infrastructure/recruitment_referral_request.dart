import 'dart:convert';
import 'dart:io';

import '../application/recruitment_referral_api_contract.dart';
import '../data/store.dart';
import 'directory_input.dart';

/// Isolated F13 request adapter. It is intentionally not registered by Api.
/// Referral reads and writes remain disabled until the privacy and authorization
/// gates are approved and the F10 identity source is available.
final class RecruitmentReferralRequest {
  RecruitmentReferralRequest(this.store);

  final Store store;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/recruitment/requests'
    '/($directoryUuid)/referrals(?:/($directoryUuid)/transition)?$',
    caseSensitive: false,
  );
  static const _maxBodyBytes = 8192;

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;

    // Path IDs are syntax-checked locators only; they do not confer company,
    // employee, referral, or permission authority.
    final hasReferral = match.group(3) != null;

    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }

    try {
      if (request.uri.hasQuery) {
        throw const FormatException('Query parameters are unsupported');
      }

      if (request.method == 'GET' && !hasReferral) {
        // No referral read path is authorized in this task.
        _deny(request.response);
        return true;
      }

      if (request.method == 'POST' && !hasReferral) {
        final body = await _body(request);
        RecruitmentReferralApiContract.parseCreate(body);
        // Keep the existing operation-ID header contract. No receipt or retry
        // is recorded here because all referral data operations remain closed.
        operationId(request);
        _deny(request.response);
        return true;
      }

      if (request.method == 'POST' && hasReferral) {
        final body = await _body(request);
        RecruitmentReferralApiContract.parseTransition(body);
        operationId(request);
        _deny(request.response);
        return true;
      }

      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on FormatException {
      jsonReply(
        request.response,
        400,
        {'error': 'invalid_recruitment_referral'},
      );
    }
    return true;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > _maxBodyBytes) {
        throw const FormatException('Request body is too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('JSON object is required');
    }
    return decoded;
  }

  void _deny(HttpResponse response) {
    // Do not disclose whether a referral, identity, permission, or consent
    // record exists. The data layer is not called from this adapter.
    jsonReply(response, 403, {'error': 'forbidden'});
  }
}
