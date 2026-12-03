import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_benefits.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeBenefitRequest {
  EmployeeBenefitRequest(this.store, this.benefits);

  final Store store;
  final EmployeeBenefits benefits;

  static final _catalog = RegExp(
    '^/v1/companies/($directoryUuid)/benefits/catalog\$',
    caseSensitive: false,
  );
  static final _providers = RegExp(
    '^/v1/companies/($directoryUuid)/benefits/providers(?:/($directoryUuid)(?:/(status))?)?\$',
    caseSensitive: false,
  );
  static final _categories = RegExp(
    '^/v1/companies/($directoryUuid)/benefits/coverage-categories(?:/($directoryUuid)(?:/(status))?)?\$',
    caseSensitive: false,
  );
  static final _plans = RegExp(
    '^/v1/companies/($directoryUuid)/benefits/plans(?:/($directoryUuid)(?:/(versions|status))?)?\$',
    caseSensitive: false,
  );
  static final _employee = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/benefits(?:/($directoryUuid)(?:/(status|history|revisions|documents/($directoryUuid)/download))?)?\$',
    caseSensitive: false,
  );
  static final _export = RegExp(
    '^/v1/companies/($directoryUuid)/benefits/enrollments/export\$',
    caseSensitive: false,
  );
  static final _uuid = RegExp('^$directoryUuid\$', caseSensitive: false);
  static final _date = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  Future<bool> handle(HttpRequest request) async {
    final matches = [
      _catalog.matchAsPrefix(request.uri.path),
      _providers.matchAsPrefix(request.uri.path),
      _categories.matchAsPrefix(request.uri.path),
      _plans.matchAsPrefix(request.uri.path),
      _employee.matchAsPrefix(request.uri.path),
      _export.matchAsPrefix(request.uri.path),
    ];
    final index = matches.indexWhere(
      (match) => match != null && match.end == request.uri.path.length,
    );
    if (index < 0) return false;
    final match = matches[index]!;
    final company = match.group(1)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (index == 0) {
        if (request.method != 'GET') return _methodNotAllowed(request);
        final branch = request.uri.queryParameters['branch_id'];
        if (branch != null && !_uuid.hasMatch(branch)) {
          throw const FormatException('Invalid branch');
        }
        final result = await benefits.listCatalog(
          actor: actor,
          company: company,
          branch: branch?.toLowerCase(),
        );
        jsonReply(request.response, 200, {
          'providers': result.providers,
          'coverage_categories': result.categories,
          'plans': result.plans,
          'can_manage_catalog': result.canManageCatalog,
          'can_enroll': result.canEnroll,
          'can_review': result.canReview,
          'can_export': result.canExport,
          'can_export_company': result.canExportCompany,
          'can_export_branch': result.canExportBranch,
        });
        return true;
      }
      if (index == 1 || index == 2 || index == 3) {
        await _catalogMutation(request, actor, company, index, match);
        return true;
      }
      if (index == 5) {
        if (request.method != 'GET') return _methodNotAllowed(request);
        final rawDate = request.uri.queryParameters['as_of'];
        if (rawDate == null) throw const FormatException('Missing as_of');
        final asOf = _dateValue(rawDate, 'as_of');
        final branch = request.uri.queryParameters['branch_id'];
        if (branch != null && !_uuid.hasMatch(branch)) {
          throw const FormatException('Invalid branch');
        }
        final enrollments = await benefits.exportEnrollments(
          actor: actor,
          company: company,
          asOf: asOf,
          branch: branch?.toLowerCase(),
        );
        jsonReply(request.response, 200, {
          'as_of': asOf,
          'branch_id': branch?.toLowerCase(),
          'enrollments': enrollments,
        });
        return true;
      }
      await _employeeRequest(request, actor, company, match);
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {
        'error': index == 4 ? 'employee_conflict' : 'benefit_conflict',
      });
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_benefit'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {
            'error': index == 4 ? 'employee_conflict' : 'benefit_conflict',
          });
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_benefit'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<void> _catalogMutation(
    HttpRequest request,
    String actor,
    String company,
    int index,
    RegExpMatch match,
  ) async {
    final id = match.group(2)?.toLowerCase();
    final action = match.group(3);
    final body = await _body(request);
    final operation = operationId(request);
    if (index == 1) {
      if (id == null && request.method == 'POST') {
        final fields = _localized(body, includeStatus: false);
        final provider = await benefits.createProvider(
          actor: actor,
          company: company,
          operation: operation,
          fields: fields,
        );
        jsonReply(request.response, 201, provider);
      } else if (id != null && request.method == 'PATCH' && action == null) {
        final fields = _localized(body, includeStatus: false);
        final updated = await benefits.changeProvider(
          actor: actor,
          company: company,
          provider: id,
          operation: operation,
          version: expectedVersion(request),
          fields: fields,
        );
        jsonReply(request.response, 200, updated);
      } else if (id != null && request.method == 'PATCH' && action == 'status') {
        final status = _status(body['status']);
        final updated = await benefits.changeProviderStatus(
          actor: actor,
          company: company,
          provider: id,
          operation: operation,
          version: expectedVersion(request),
          status: status,
        );
        jsonReply(request.response, 200, updated);
      } else {
        _methodNotAllowed(request);
      }
      return;
    }
    if (index == 2) {
      if (id == null && request.method == 'POST') {
        final fields = _localized(body, includeStatus: false);
        final category = await benefits.createCategory(
          actor: actor,
          company: company,
          operation: operation,
          fields: fields,
        );
        jsonReply(request.response, 201, category);
      } else if (id != null && request.method == 'PATCH' && action == null) {
        final fields = _localized(body, includeStatus: false);
        final updated = await benefits.changeCategory(
          actor: actor,
          company: company,
          category: id,
          operation: operation,
          version: expectedVersion(request),
          fields: fields,
        );
        jsonReply(request.response, 200, updated);
      } else if (id != null && request.method == 'PATCH' && action == 'status') {
        final status = _status(body['status']);
        final updated = await benefits.changeCategoryStatus(
          actor: actor,
          company: company,
          category: id,
          operation: operation,
          version: expectedVersion(request),
          status: status,
        );
        jsonReply(request.response, 200, updated);
      } else {
        _methodNotAllowed(request);
      }
      return;
    }
    if (id == null && request.method == 'POST') {
      final fields = _planFields(body, includeCode: true);
      final created = await benefits.createPlan(
        actor: actor,
        company: company,
        operation: operation,
        fields: fields,
      );
      jsonReply(request.response, 201, created);
    } else if (id != null && action == 'versions' && request.method == 'POST') {
      final fields = _planFields(body, includeCode: false);
      final result = await benefits.createPlanVersion(
        actor: actor,
        company: company,
        plan: id,
        operation: operation,
        version: expectedVersion(request),
        fields: fields,
      );
      jsonReply(request.response, 201, result);
    } else if (id != null && action == 'status' && request.method == 'PATCH') {
      final status = _string(body, 'status', max: 16);
      if (!{'active', 'archived'}.contains(status)) {
        throw const FormatException('Invalid plan status');
      }
      final result = await benefits.changePlanStatus(
        actor: actor,
        company: company,
        plan: id,
        operation: operation,
        version: expectedVersion(request),
        status: status,
      );
      jsonReply(request.response, 200, result);
    } else {
      _methodNotAllowed(request);
    }
  }

  Future<void> _employeeRequest(
    HttpRequest request,
    String actor,
    String company,
    RegExpMatch match,
  ) async {
    final employee = match.group(2)!.toLowerCase();
    final enrollment = match.group(3)?.toLowerCase();
    final action = match.group(4);
    final document = match.group(5)?.toLowerCase();
    if (enrollment == null && request.method == 'GET') {
      final result = await benefits.listEnrollments(
        actor: actor,
        company: company,
        employee: employee,
      );
      jsonReply(request.response, 200, {
        'enrollments': result.enrollments,
        'can_enroll': result.canEnroll,
        'can_review': result.canReview,
      });
      return;
    }
    if (enrollment == null && request.method == 'POST') {
      final body = await _body(request);
      final dependents = _dependents(body['dependents']);
      final documents = _uuidList(body['document_ids'], 'document_ids');
      final result = await benefits.requestEnrollment(
        actor: actor,
        company: company,
        employee: employee,
        operation: operationId(request),
        employeeVersion: expectedVersion(request),
        plan: _uuidField(body, 'plan_id'),
        effectiveFrom: _dateValue(body['effective_from'], 'effective_from'),
        dependents: dependents,
        documentIds: documents,
      );
      jsonReply(request.response, 201, result);
      return;
    }
    if (enrollment == null || action == null) {
      _methodNotAllowed(request);
      return;
    }
    if (action.startsWith('documents/') && document != null &&
        request.method == 'GET') {
      final result = await benefits.downloadDocument(
        actor: actor,
        company: company,
        employee: employee,
        enrollment: enrollment,
        document: document,
      );
      jsonReply(request.response, 200, result);
    } else if (action == 'history' && request.method == 'GET') {
      final result = await benefits.history(
        actor: actor,
        company: company,
        employee: employee,
        enrollment: enrollment,
      );
      jsonReply(request.response, 200, {'history': result});
    } else if (action == 'status' && request.method == 'PATCH') {
      final body = await _body(request);
      final status = _string(body, 'status', max: 16);
      final result = await benefits.changeEnrollmentStatus(
        actor: actor,
        company: company,
        employee: employee,
        enrollment: enrollment,
        operation: operationId(request),
        version: expectedVersion(request),
        status: status,
        effectiveOn: _dateValue(body['effective_on'], 'effective_on'),
        reason: _string(body, 'reason', max: 1000, optional: true),
      );
      jsonReply(request.response, 200, result);
    } else if (action == 'revisions' && request.method == 'POST') {
      final body = await _body(request);
      final result = await benefits.reviseEnrollment(
        actor: actor,
        company: company,
        employee: employee,
        enrollment: enrollment,
        operation: operationId(request),
        version: expectedVersion(request),
        plan: _uuidField(body, 'plan_id'),
        effectiveFrom: _dateValue(body['effective_from'], 'effective_from'),
        dependents: _dependents(body['dependents']),
        documentIds: _uuidList(body['document_ids'], 'document_ids'),
      );
      jsonReply(request.response, 201, result);
    } else {
      _methodNotAllowed(request);
    }
  }

  Map<String, String> _localized(
    Map<String, dynamic> body, {
    required bool includeStatus,
  }) {
    final code = _string(body, 'code', max: 32).toUpperCase();
    if (!RegExp(r'^[A-Z0-9_-]{2,32}$').hasMatch(code)) {
      throw const FormatException('Invalid code');
    }
    return {
      'code': code,
      for (final lang in ['ar', 'en', 'fr'])
        'name_$lang': _string(body, 'name_$lang', max: 160),
      if (includeStatus) 'status': _status(body['status']),
    };
  }

  Map<String, Object?> _planFields(
    Map<String, dynamic> body, {
    required bool includeCode,
  }) {
    final provider = _uuidField(body, 'provider_id');
    final category = _uuidField(body, 'coverage_category_id');
    final dependentsRequired = body['dependents_required'];
    if (dependentsRequired is! bool) {
      throw const FormatException('Invalid dependents_required');
    }
    final employeeContribution = _minor(body['employee_contribution_minor']);
    final employerContribution = _minor(body['employer_contribution_minor']);
    final currencyValue = body['currency'];
    String? currency;
    if (currencyValue != null && currencyValue != '') {
      if (currencyValue is! String || !RegExp(r'^[A-Z]{3}$').hasMatch(currencyValue)) {
        throw const FormatException('Invalid currency');
      }
      currency = currencyValue;
    }
    if ((employeeContribution != null || employerContribution != null) && currency == null) {
      throw const FormatException('Currency is required for contributions');
    }
    final effectiveFrom = _dateValue(body['effective_from'], 'effective_from');
    final rawTo = body['effective_to'];
    final effectiveTo = rawTo == null || rawTo == ''
        ? null
        : _dateValue(rawTo, 'effective_to');
    if (effectiveTo != null && effectiveTo.compareTo(effectiveFrom) < 0) {
      throw const FormatException('Invalid effective date range');
    }
    return {
      if (includeCode) 'code': _code(body),
      'provider_id': provider,
      'coverage_category_id': category,
      for (final lang in ['ar', 'en', 'fr'])
        'name_$lang': _string(body, 'name_$lang', max: 160),
      'effective_from': effectiveFrom,
      'effective_to': effectiveTo,
      'dependents_required': dependentsRequired,
      'employee_contribution_minor': employeeContribution,
      'employer_contribution_minor': employerContribution,
      'currency': currency,
    };
  }

  String _code(Map<String, dynamic> body) {
    final value = _string(body, 'code', max: 32).toUpperCase();
    if (!RegExp(r'^[A-Z0-9_-]{2,32}$').hasMatch(value)) {
      throw const FormatException('Invalid code');
    }
    return value;
  }

  String _status(Object? value) {
    if (value is! String || !{'active', 'archived'}.contains(value)) {
      throw const FormatException('Invalid status');
    }
    return value;
  }

  int? _minor(Object? value) {
    if (value == null) return null;
    if (value is! int || value < 0 || value > 9000000000000000) {
      throw const FormatException('Invalid fixed contribution');
    }
    return value;
  }

  List<Map<String, String>> _dependents(Object? value) {
    if (value == null) return const [];
    if (value is! List || value.length > 20) {
      throw const FormatException('Invalid dependent list');
    }
    return value.map((item) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Invalid dependent');
      }
      return {
        'name': _string(item, 'name', max: 160),
        'relationship': _string(item, 'relationship', max: 80),
      };
    }).toList();
  }

  List<String> _uuidList(Object? value, String field) {
    if (value == null) return const [];
    if (value is! List || value.length > 20) {
      throw FormatException('Invalid $field');
    }
    return value.map((item) {
      if (item is! String || !_uuid.hasMatch(item)) {
        throw FormatException('Invalid $field');
      }
      return item.toLowerCase();
    }).toList();
  }

  String _uuidField(Map<String, dynamic> body, String name) {
    final value = body[name];
    if (value is! String || !_uuid.hasMatch(value)) {
      throw FormatException('Invalid $name');
    }
    return value.toLowerCase();
  }

  String _string(
    Map<String, dynamic> body,
    String name, {
    required int max,
    bool optional = false,
  }) {
    final value = body[name] ?? (optional ? '' : null);
    if (value is! String || value.contains('\u0000') ||
        value.trim().length > max || (!optional && value.trim().isEmpty)) {
      throw FormatException('Invalid $name');
    }
    return value.trim();
  }

  String _dateValue(Object? value, String name) {
    if (value is! String || !_date.hasMatch(value)) {
      throw FormatException('Invalid $name');
    }
    final parts = value.split('-').map(int.parse).toList();
    final date = DateTime.utc(parts[0], parts[1], parts[2]);
    if (parts[0] < 1 ||
        date.year != parts[0] ||
        date.month != parts[1] ||
        date.day != parts[2]) {
      throw FormatException('Invalid $name');
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 65536) {
        throw const FormatException('Body too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid JSON object');
    }
    return decoded;
  }

  bool _methodNotAllowed(HttpRequest request) {
    jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    return true;
  }
}
