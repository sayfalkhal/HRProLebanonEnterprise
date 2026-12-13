import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_contract_templates.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeContractTemplateRequest {
  EmployeeContractTemplateRequest(this.store, this.templates);

  final Store store;
  final EmployeeContractTemplates templates;
  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/contract-templates(?:/($directoryUuid)(?:/(archive))?)?\$',
    caseSensitive: false,
  );
  static const _contractTypes = {
    'open_ended',
    'fixed_term',
    'part_time',
    'temporary',
    'consultancy',
    'internship',
  };

  Future<bool> handle(HttpRequest request) async {
    final match = _route.firstMatch(request.uri.path);
    if (match == null) return false;
    final company = match.group(1)!.toLowerCase();
    final templateId = match.group(2)?.toLowerCase();
    final action = match.group(3);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && templateId == null) {
        jsonReply(request.response, 200, {
          'templates': await templates.list(actor: actor, company: company),
        });
        return true;
      }
      if (request.method == 'POST' && templateId == null) {
        final template = _template(await _body(request));
        final created = await templates.create(
          actor: actor,
          company: company,
          operation: operationId(request),
          template: template,
        );
        jsonReply(request.response, 201, {'template': created});
        return true;
      }
      if (request.method == 'PUT' && templateId != null && action == null) {
        final template = _template(await _body(request));
        final saved = await templates.update(
          actor: actor,
          company: company,
          templateId: templateId,
          operation: operationId(request),
          expectedVersion: expectedVersion(request),
          template: template,
        );
        jsonReply(request.response, 200, {'template': saved});
        return true;
      }
      if (request.method == 'POST' &&
          templateId != null &&
          action == 'archive') {
        final archived = await templates.archive(
          actor: actor,
          company: company,
          templateId: templateId,
          operation: operationId(request),
          expectedVersion: expectedVersion(request),
        );
        jsonReply(request.response, 200, {'template': archived});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_contract_template'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22P02':
          jsonReply(request.response, 400, {
            'error': 'invalid_contract_template',
          });
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _template(Map<String, dynamic> body) {
    final name = body['name'];
    final type = body['contract_type'];
    if (name is! String || name.trim().isEmpty || name.trim().length > 100) {
      throw const FormatException('Invalid template name');
    }
    if (type is! String || !_contractTypes.contains(type)) {
      throw const FormatException('Invalid contract type');
    }
    final raw = body['details'];
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('Invalid contract template details');
    }
    String text(String key, int maximum, {bool required = false}) {
      final value = raw[key] ?? '';
      if (value is! String ||
          value.trim().length > maximum ||
          (required && value.trim().isEmpty)) {
        throw FormatException('Invalid template $key');
      }
      return value.trim();
    }

    final salary = raw['salary_amount'];
    if (salary is! String ||
        !RegExp(r'^\d{1,15}(?:\.\d{1,2})?$').hasMatch(salary)) {
      throw const FormatException('Invalid template salary');
    }
    final currency = raw['salary_currency'];
    if (currency is! String || !{'LBP', 'USD', 'EUR'}.contains(currency)) {
      throw const FormatException('Invalid template currency');
    }
    final frequency = raw['pay_frequency'];
    if (frequency is! String ||
        !{'monthly', 'weekly', 'daily', 'hourly'}.contains(frequency)) {
      throw const FormatException('Invalid template pay frequency');
    }
    int? wholeNumber(String key, int maximum) {
      final value = raw[key];
      if (value == null) return null;
      if (value is! int || value < 0 || value > maximum) {
        throw FormatException('Invalid template $key');
      }
      return value;
    }

    final allowances = raw['allowances'] ?? const <dynamic>[];
    if (allowances is! List || allowances.length > 20) {
      throw const FormatException('Invalid template allowances');
    }
    final cleanAllowances = <Map<String, String>>[];
    for (final value in allowances) {
      if (value is! Map<String, dynamic>) {
        throw const FormatException('Invalid template allowance');
      }
      final allowanceName = value['name'];
      final amount = value['amount'];
      if (allowanceName is! String ||
          allowanceName.trim().isEmpty ||
          allowanceName.trim().length > 80 ||
          amount is! String ||
          !RegExp(r'^\d{1,15}(?:\.\d{1,2})?$').hasMatch(amount)) {
        throw const FormatException('Invalid template allowance');
      }
      cleanAllowances.add({'name': allowanceName.trim(), 'amount': amount});
    }

    final details = <String, dynamic>{
      'position_title': text('position_title', 160, required: true),
      'work_location': text('work_location', 240),
      'salary_amount': salary,
      'salary_currency': currency,
      'pay_frequency': frequency,
      'allowances': cleanAllowances,
      'work_hours_per_week': wholeNumber('work_hours_per_week', 168),
      'annual_leave_days': wholeNumber('annual_leave_days', 366),
      'work_schedule': text('work_schedule', 400),
      'terms': text('terms', 6000),
      'additional_clauses': text('additional_clauses', 4000),
    };
    if (utf8.encode(jsonEncode(details)).length > 14000) {
      throw const FormatException('Template details are too large');
    }
    return {'name': name.trim(), 'contract_type': type, 'details': details};
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid contract template request');
    }
    return decoded;
  }
}
