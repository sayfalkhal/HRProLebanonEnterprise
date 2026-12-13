import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class RecruitmentOffer {
  const RecruitmentOffer(this.json);
  final Map<String, dynamic> json;
  String get id => json['offer_id'] as String? ?? '';
  String get invitationId => json['invitation_id'] as String? ?? '';
  int get seatOrdinal => json['seat_ordinal'] as int? ?? 0;
  String get status => json['status'] as String? ?? 'unknown';
  int get version => json['version'] as int? ?? 0;
  String get salaryAmount => json['salary_amount'] as String? ?? '';
  String get salaryCurrency => json['salary_currency'] as String? ?? '';
  String get payPeriod => json['pay_period'] as String? ?? '';
  String? get expectedStartDate => json['expected_start_date'] as String?;
  String? get expiresAt => json['expires_at'] as String?;
  String? get actualStartDate => json['actual_start_date'] as String?;
  String? get employeeId => json['employee_id'] as String?;
  factory RecruitmentOffer.fromJson(Map<String, dynamic> value) =>
      RecruitmentOffer(Map<String, dynamic>.from(value));
}

class RecruitmentOfferList {
  const RecruitmentOfferList({required this.offers, required this.capabilities});
  final List<RecruitmentOffer> offers;
  final Map<String, dynamic> capabilities;
}

class RecruitmentOfferClient {
  const RecruitmentOfferClient(this.host);
  final HostClient host;

  String _path(String company, String request) =>
      '/v1/companies/' + company + '/recruitment/requests/' + request + '/offers';

  Future<RecruitmentOfferList> list({
    required String token, required String companyId, required String requestId,
  }) async {
    final body = await _request('GET', _path(companyId, requestId), token: token);
    final rows = body['items'];
    final rawCapabilities = body['capabilities'];
    if (rows is! List || rawCapabilities is! Map) {
      throw const FormatException('Invalid offer list response.');
    }
    return RecruitmentOfferList(
      offers: rows.map((row) => RecruitmentOffer.fromJson(
        Map<String, dynamic>.from(row as Map),
      )).toList(growable: false),
      capabilities: Map<String, dynamic>.from(rawCapabilities),
    );
  }

  Future<Map<String, dynamic>> create({
    required String token, required String companyId, required String requestId,
    required String invitationId, required String salaryAmount,
    required String salaryCurrency, required String payPeriod,
    required String expectedStartDate, required String expiresAt,
  }) => _request('POST', _path(companyId, requestId), token: token,
    operationId: newRecruitmentOfferOperationId(), body: {
      'invitation_id': invitationId,
      'salary_amount': salaryAmount,
      'salary_currency': salaryCurrency,
      'pay_period': payPeriod,
      'expected_start_date': expectedStartDate,
      'expires_at': expiresAt,
    });

  Future<Map<String, dynamic>> updateDraft({
    required String token, required String companyId, required String requestId,
    required RecruitmentOffer offer, required String salaryAmount,
    required String salaryCurrency, required String payPeriod,
    required String expectedStartDate, required String expiresAt,
  }) => _request('PATCH', _path(companyId, requestId) + '/' + offer.id,
    token: token, operationId: newRecruitmentOfferOperationId(),
    version: offer.version, body: {
      'salary_amount': salaryAmount,
      'salary_currency': salaryCurrency,
      'pay_period': payPeriod,
      'expected_start_date': expectedStartDate,
      'expires_at': expiresAt,
    });

  Future<Map<String, dynamic>> submit({
    required String token, required String companyId, required String requestId,
    required RecruitmentOffer offer,
  }) => _transition(token, companyId, requestId, offer, 'submit');

  Future<Map<String, dynamic>> approve({
    required String token, required String companyId, required String requestId,
    required RecruitmentOffer offer,
  }) => _transition(token, companyId, requestId, offer, 'approve');

  Future<Map<String, dynamic>> _transition(
    String token, String company, String request,
    RecruitmentOffer offer, String action,
  ) => _request('POST', _path(company, request) + '/' + offer.id + '/' + action,
    token: token, operationId: newRecruitmentOfferOperationId(),
    version: offer.version);

  Future<Map<String, dynamic>> confirmActualStart({
    required String token, required String companyId, required String requestId,
    required RecruitmentOffer offer, required String employeeId,
    required String actualStartDate,
  }) => _request('POST',
    _path(companyId, requestId) + '/' + offer.id + '/actual-start',
    token: token, operationId: newRecruitmentOfferOperationId(),
    version: offer.version, body: {
      'version': offer.version,
      'employee_id': employeeId,
      'actual_start_date': actualStartDate,
    });

  Future<Map<String, dynamic>> _request(
    String method, String path, {
    required String token, String? operationId, int? version,
    Map<String, dynamic>? body,
  }) async {
    final request = http.Request(method, host.base.replace(path: path))
      ..followRedirects = false
      ..headers.addAll({
        'accept': 'application/json',
        'authorization': 'Bearer ' + token,
        if (operationId != null) 'x-operation-id': operationId,
        if (version != null) 'if-match': version.toString(),
      });
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      final response = await http.Response.fromStream(
        await host.client.send(request),
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode == 401) throw const HostError(ApiFailure.unauthorized);
      if (response.statusCode == 403) throw const HostError(ApiFailure.forbidden);
      if (response.statusCode == 409) throw const HostError(ApiFailure.conflict);
      if (response.statusCode == 429) throw const HostError(ApiFailure.rateLimited);
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw const HostError(ApiFailure.unavailable);
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid offer response.');
      }
      return decoded;
    } on HostError {
      rethrow;
    } on TimeoutException {
      throw const HostError(ApiFailure.unavailable);
    } on http.ClientException {
      throw const HostError(ApiFailure.unavailable);
    } on FormatException {
      rethrow;
    }
  }
}

String newRecruitmentOfferOperationId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  return hex.substring(0, 8) + '-' + hex.substring(8, 12) + '-' +
      hex.substring(12, 16) + '-' + hex.substring(16, 20) + '-' + hex.substring(20);
}
