import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'host_client.dart';

class ExpenseClaimLimitCategory {
  const ExpenseClaimLimitCategory({
    required this.id,
    required this.code,
    required this.labelAr,
    required this.labelEn,
    required this.labelFr,
    this.active = true,
  });

  final String id;
  final String code;
  final String labelAr;
  final String labelEn;
  final String labelFr;
  final bool active;

  String label(String language) => switch (language) {
    'ar' => labelAr,
    'fr' => labelFr,
    _ => labelEn,
  };

  factory ExpenseClaimLimitCategory.fromJson(Map<String, dynamic> row) =>
      ExpenseClaimLimitCategory(
        id: row['id'] as String,
        code: row['code'] as String,
        labelAr: row['label_ar'] as String,
        labelEn: row['label_en'] as String,
        labelFr: row['label_fr'] as String,
        active: row['active'] == true,
      );
}

class ExpenseClaimLimitRecord {
  const ExpenseClaimLimitRecord({
    required this.id,
    required this.branchId,
    required this.categoryId,
    required this.currency,
    required this.jobTitleId,
    required this.effectiveFrom,
    required this.effectiveTo,
    required this.kind,
    required this.maximumAmount,
    required this.active,
    required this.version,
  });

  final String id;
  final String? branchId;
  final String categoryId;
  final String currency;
  final String? jobTitleId;
  final String effectiveFrom;
  final String? effectiveTo;
  final String kind;
  final String? maximumAmount;
  final bool active;
  final int version;

  factory ExpenseClaimLimitRecord.fromJson(Map<String, dynamic> row) =>
      ExpenseClaimLimitRecord(
        id: row['id'] as String,
        branchId: row['branch_id'] as String?,
        categoryId: row['category_id'] as String,
        currency: row['currency'] as String,
        jobTitleId: row['job_title_id'] as String?,
        effectiveFrom: row['effective_from'] as String,
        effectiveTo: row['effective_to'] as String?,
        kind: row['limit_kind'] as String,
        maximumAmount: row['maximum_amount'] as String?,
        active: row['active'] == true,
        version: row['version'] as int,
      );
}

class ExpenseClaimLimitSnapshot {
  const ExpenseClaimLimitSnapshot({
    required this.limits,
    required this.categories,
    required this.currencies,
    required this.canConfigure,
  });

  final List<ExpenseClaimLimitRecord> limits;
  final List<ExpenseClaimLimitCategory> categories;
  final List<String> currencies;
  final bool canConfigure;
}

abstract interface class ExpenseClaimLimitClient {
  Future<ExpenseClaimLimitSnapshot> load(
    String token,
    String companyId, {
    String? branchId,
  });

  Future<void> create(
    String token,
    String companyId, {
    required String? branchId,
    required Map<String, Object?> fields,
    required String operationId,
  });

  Future<void> update(
    String token,
    String companyId,
    ExpenseClaimLimitRecord limit, {
    required Map<String, Object?> fields,
    required String operationId,
  });
}

/// Client for exact-scope F42 per-claim limits. Amounts stay decimal strings;
/// the desktop does not calculate, convert, or aggregate financial values.
class HostExpenseClaimLimitClient implements ExpenseClaimLimitClient {
  const HostExpenseClaimLimitClient(this.host);

  final HostClient host;

  @override
  Future<ExpenseClaimLimitSnapshot> load(
    String token,
    String companyId, {
    String? branchId,
  }) async {
    final query = branchId == null ? null : {'branch_id': branchId};
    final responses = await Future.wait([
      _request(
        'GET',
        '/v1/companies/$companyId/expense-claim-limits',
        token: token,
        query: query,
      ),
      host.expenseClaimCategories(token, companyId, branchId: branchId),
      host.expenseClaimCurrencies(token, companyId, branchId: branchId),
    ]);
    final limitBody = responses[0] as Map<String, dynamic>;
    final categoryBody = responses[1] as Map<String, dynamic>;
    final currencyBody = responses[2] as Map<String, dynamic>;
    final capabilities = limitBody['capabilities'];
    final categories = _maps(categoryBody['categories'])
        .map(ExpenseClaimLimitCategory.fromJson)
        .toList();
    final currencies = _maps(currencyBody['currencies'])
        .where((row) => row['active'] == true)
        .map((row) => row['currency'])
        .whereType<String>()
        .toSet()
        .toList()
      ..sort();
    final limits = _maps(limitBody['limits'])
        .map(ExpenseClaimLimitRecord.fromJson)
        .toList();
    if (limits.any((row) => row.branchId != branchId)) {
      throw const FormatException('Server returned a limit outside the requested exact scope.');
    }
    return ExpenseClaimLimitSnapshot(
      limits: limits,
      categories: categories,
      currencies: currencies,
      canConfigure: capabilities is Map && capabilities['can_configure'] == true,
    );
  }

  @override
  Future<void> create(
    String token,
    String companyId, {
    required String? branchId,
    required Map<String, Object?> fields,
    required String operationId,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$companyId/expense-claim-limits',
      token: token,
      query: branchId == null ? null : {'branch_id': branchId},
      headers: {'x-operation-id': operationId},
      body: {...fields, 'branch_id': branchId},
    );
  }

  @override
  Future<void> update(
    String token,
    String companyId,
    ExpenseClaimLimitRecord limit, {
    required Map<String, Object?> fields,
    required String operationId,
  }) async {
    await _request(
      'PATCH',
      '/v1/companies/$companyId/expense-claim-limits/${limit.id}',
      token: token,
      query: limit.branchId == null ? null : {'branch_id': limit.branchId!},
      headers: {
        'if-match': '${limit.version}',
        'x-operation-id': operationId,
      },
      body: {...fields, 'branch_id': limit.branchId},
    );
  }

  List<Map<String, dynamic>> _maps(Object? value) => value is List
      ? [
          for (final row in value)
            if (row is Map) Map<String, dynamic>.from(row),
        ]
      : const [];

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    required String token,
    Map<String, String>? query,
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final request = http.Request(
      method,
      host.base.replace(path: path, queryParameters: query),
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
