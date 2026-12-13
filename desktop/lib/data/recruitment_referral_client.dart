import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'host_client.dart';

/// A privacy-minimal view of a recruitment referral.
///
/// Candidate identity and referral source data are deliberately absent. The
/// server resolves an opaque, consented source reference and returns only
/// referral state and capabilities.
class RecruitmentReferral {
  const RecruitmentReferral({
    required this.id,
    required this.status,
    required this.version,
    this.capabilities = const {},
  });

  static const statuses = {
    'submitted',
    'under_review',
    'accepted',
    'rejected',
    'withdrawn',
  };

  final String id;
  final String status;
  final int version;
  final Map<String, dynamic> capabilities;

  factory RecruitmentReferral.fromJson(Map<String, dynamic> json) {
    _requireOnlyKeys(json, const {
      'referral_id',
      'id',
      'status',
      'version',
      'capabilities',
    }, 'referral');
    final id = json['referral_id'] ?? json['id'];
    final status = json['status'];
    final version = json['version'];
    if (id is! String || id.isEmpty ||
        status is! String || !statuses.contains(status) ||
        version is! int || version < 1) {
      throw const FormatException('Invalid recruitment referral.');
    }
    return RecruitmentReferral(
      id: id,
      status: status,
      version: version,
      capabilities: _capabilitiesOrEmpty(json['capabilities']),
    );
  }
}

class RecruitmentReferralList {
  const RecruitmentReferralList({
    required this.items,
    required this.capabilities,
  });

  final List<RecruitmentReferral> items;
  final Map<String, dynamic> capabilities;

  factory RecruitmentReferralList.fromJson(Map<String, dynamic> json) {
    _requireOnlyKeys(json, const {'items', 'capabilities'}, 'referral list');
    final rows = json['items'];
    if (rows is! List || json['capabilities'] is! Map) {
      throw const FormatException('Invalid recruitment referral list.');
    }
    return RecruitmentReferralList(
      items: rows.map((row) {
        if (row is! Map) {
          throw const FormatException('Invalid recruitment referral.');
        }
        return RecruitmentReferral.fromJson(Map<String, dynamic>.from(row));
      }).toList(growable: false),
      capabilities: _capabilities(json['capabilities']),
    );
  }
}

/// Company/request scoped F13 referral access.
///
/// This client is intentionally not wired into application providers. F10
/// consent and privacy gates must be completed before any caller activates it.
class RecruitmentReferralClient {
  const RecruitmentReferralClient(this.host);

  final HostClient host;

  String _path(String company, String request, [String? suffix]) =>
      '/v1/companies/${Uri.encodeComponent(company)}/recruitment/requests/'
      '${Uri.encodeComponent(request)}/referrals${suffix ?? ''}';

  Future<RecruitmentReferralList> list({
    required String token,
    required String company,
    required String request,
  }) async => RecruitmentReferralList.fromJson(
        await _request('GET', _path(company, request), token: token),
      );

  /// Submits only the opaque source reference obtained after recorded consent.
  /// This method has no parameters for candidate identity or personal data.
  Future<RecruitmentReferral> create({
    required String token,
    required String company,
    required String request,
    required String sourceToken,
    required String operationId,
  }) async {
    if (sourceToken.trim().isEmpty) {
      throw ArgumentError.value(sourceToken, 'sourceToken', 'Must not be empty.');
    }
    if (operationId.trim().isEmpty) {
      throw ArgumentError.value(operationId, 'operationId', 'Must not be empty.');
    }
    return RecruitmentReferral.fromJson(await _request(
      'POST',
      _path(company, request),
      token: token,
      operationId: operationId,
      body: {'source_token': sourceToken},
    ));
  }

  /// Applies a permitted referral state transition using optimistic locking.
  /// The server remains responsible for role, branch, self-review, and consent
  /// checks. This client enforces the immutable state graph locally as well.
  Future<RecruitmentReferral> transition({
    required String token,
    required String company,
    required String request,
    required RecruitmentReferral referral,
    required String toStatus,
    required String operationId,
  }) async {
    final permitted = switch (referral.status) {
      'submitted' => const {'under_review', 'withdrawn'},
      'under_review' => const {'accepted', 'rejected'},
      _ => const <String>{},
    };
    if (!permitted.contains(toStatus)) {
      throw ArgumentError.value(
        toStatus,
        'toStatus',
        'Invalid recruitment referral transition.',
      );
    }
    if (operationId.trim().isEmpty) {
      throw ArgumentError.value(operationId, 'operationId', 'Must not be empty.');
    }
    return RecruitmentReferral.fromJson(await _request(
      'POST',
      _path(
        company,
        request,
        '/${Uri.encodeComponent(referral.id)}/transition',
      ),
      token: token,
      operationId: operationId,
      version: referral.version,
      body: {'to_status': toStatus},
    ));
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
      ..followRedirects = false
      ..headers.addAll({
        'accept': 'application/json',
        'authorization': 'Bearer $token',
        if (operationId != null) 'x-operation-id': operationId,
        if (version != null) 'if-match': '$version',
      });
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      final response = await (() async {
        return http.Response.fromStream(await host.client.send(request));
      })().timeout(const Duration(seconds: 12));
      if (response.statusCode == 401) {
        throw const HostError(ApiFailure.unauthorized);
      }
      if (response.statusCode == 403) {
        throw const HostError(ApiFailure.forbidden);
      }
      if (response.statusCode == 429) {
        throw const HostError(ApiFailure.rateLimited);
      }
      if (response.statusCode == 409 || response.statusCode == 412) {
        throw const HostError(ApiFailure.conflict);
      }
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw const HostError(ApiFailure.unavailable);
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid recruitment referral response.');
      }
      return decoded;
    } on HostError {
      rethrow;
    } on FormatException {
      rethrow;
    } on TimeoutException {
      throw const HostError(ApiFailure.unavailable);
    } on http.ClientException {
      throw const HostError(ApiFailure.unavailable);
    }
  }
}

const _referralCapabilityKeys = {
  'read',
  'submit',
  'manage',
  'identity_source_available',
};

Map<String, dynamic> _capabilities(Object? value) {
  if (value is! Map) {
    throw const FormatException('Invalid referral capabilities.');
  }
  final capabilities = Map<String, dynamic>.from(value);
  if (capabilities.entries.any((entry) =>
      !_referralCapabilityKeys.contains(entry.key) || entry.value is! bool)) {
    throw const FormatException('Unsupported referral capabilities.');
  }
  return capabilities;
}

Map<String, dynamic> _capabilitiesOrEmpty(Object? value) =>
    value == null ? const {} : _capabilities(value);

void _requireOnlyKeys(
  Map<String, dynamic> value,
  Set<String> allowed,
  String label,
) {
  if (value.keys.any((key) => !allowed.contains(key))) {
    throw FormatException('Unsupported fields in $label.');
  }
}
