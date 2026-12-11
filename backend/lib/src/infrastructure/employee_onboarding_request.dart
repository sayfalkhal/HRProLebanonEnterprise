import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_onboarding.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeOnboardingRequest {
  EmployeeOnboardingRequest(this.store, this.onboarding);

  final Store store;
  final EmployeeOnboarding onboarding;

  static final _templatesRoute = RegExp(
    '^/v1/companies/($directoryUuid)/onboarding/templates'
    '(?:/($directoryUuid)(?:/(archive))?)?\$',
    caseSensitive: false,
  );
  static final _startRoute = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/onboarding\$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final templateMatch = _templatesRoute.matchAsPrefix(request.uri.path);
    final startMatch = _startRoute.matchAsPrefix(request.uri.path);
    final match = templateMatch ?? startMatch;
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final templateId = templateMatch?.group(2)?.toLowerCase();
    final action = templateMatch?.group(3);
    final employeeId = startMatch?.group(2)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.uri.hasQuery) {
        throw const FormatException('Query unsupported');
      }
      if (templateMatch != null && request.method == 'GET' && templateId == null) {
        jsonReply(request.response, 200, {
          'templates': await onboarding.listTemplates(
            actor: actor,
            company: company,
          ),
        });
        return true;
      }
      if (templateMatch != null && request.method == 'POST' && templateId == null) {
        final template = _template(await _body(request));
        final created = await onboarding.createTemplate(
          actor: actor,
          company: company,
          operation: operationId(request),
          name: template['name'] as String,
          branchId: template['branch_id'] as String?,
          steps: template['steps'] as List<Map<String, dynamic>>,
        );
        jsonReply(request.response, 201, {'template': created});
        return true;
      }
      if (templateMatch != null &&
          request.method == 'PUT' &&
          templateId != null &&
          action == null) {
        final template = _template(await _body(request));
        final saved = await onboarding.updateTemplate(
          actor: actor,
          company: company,
          templateId: templateId,
          operation: operationId(request),
          expectedVersion: expectedVersion(request),
          name: template['name'] as String,
          branchId: template['branch_id'] as String?,
          steps: template['steps'] as List<Map<String, dynamic>>,
        );
        jsonReply(request.response, 200, {'template': saved});
        return true;
      }
      if (templateMatch != null &&
          request.method == 'POST' &&
          templateId != null &&
          action == 'archive') {
        final archived = await onboarding.archiveTemplate(
          actor: actor,
          company: company,
          templateId: templateId,
          operation: operationId(request),
          expectedVersion: expectedVersion(request),
        );
        jsonReply(request.response, 200, {'template': archived});
        return true;
      }
      if (startMatch != null && request.method == 'POST') {
        final body = await _body(request);
        if (!_exactKeys(body, {
          'template_id',
          'employee_version',
          'template_version',
          'responsible_employee_ids',
        })) {
          throw const FormatException('Invalid onboarding start');
        }
        final template = _uuid(body['template_id'], 'template_id');
        final employeeVersion = _positiveVersion(body['employee_version']);
        final templateVersion = _positiveVersion(body['template_version']);
        final assignees = _uuidList(body['responsible_employee_ids']);
        final started = await onboarding.startForEmployee(
          actor: actor,
          company: company,
          operation: operationId(request),
          employee: employeeId!,
          templateId: template,
          employeeVersion: employeeVersion,
          templateVersion: templateVersion,
          responsibleEmployeeIds: assignees,
        );
        jsonReply(request.response, 201, {'onboarding': started});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'onboarding_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_onboarding_request'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'onboarding_conflict'});
        case '23514' || '22P02' || '22007' || '22023':
          jsonReply(request.response, 400, {
            'error': 'invalid_onboarding_request',
          });
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _template(Map<String, dynamic> body) {
    if (!_exactKeys(body, {'name', 'branch_id', 'steps'})) {
      throw const FormatException('Invalid onboarding template');
    }
    final rawName = body['name'];
    if (rawName is! String || rawName.trim().isEmpty || rawName.trim().length > 120) {
      throw const FormatException('Invalid onboarding template name');
    }
    final rawBranch = body['branch_id'];
    final branch = rawBranch == null ? null : _uuid(rawBranch, 'branch_id');
    final rawSteps = body['steps'];
    if (rawSteps is! List || rawSteps.isEmpty || rawSteps.length > 100) {
      throw const FormatException('Invalid onboarding template steps');
    }
    final steps = <Map<String, dynamic>>[];
    for (final raw in rawSteps) {
      if (raw is! Map<String, dynamic> || !_exactKeys(raw, {'title'})) {
        throw const FormatException('Invalid onboarding template step');
      }
      final title = raw['title'];
      if (title is! String || title.trim().isEmpty || title.trim().length > 200) {
        throw const FormatException('Invalid onboarding template step title');
      }
      steps.add({'title': title.trim()});
    }
    return {'name': rawName.trim(), 'branch_id': branch, 'steps': steps};
  }

  bool _exactKeys(Map<String, dynamic> value, Set<String> expected) =>
      value.keys.toSet().length == expected.length &&
      value.keys.toSet().containsAll(expected);

  String _uuid(Object? value, String field) {
    if (value is! String ||
        !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $field');
    }
    return value.toLowerCase();
  }

  int _positiveVersion(Object? value) {
    if (value is! int || value < 1 || value > 2147483647) {
      throw const FormatException('Invalid version');
    }
    return value;
  }

  List<String> _uuidList(Object? value) {
    if (value is! List || value.length > 100) {
      throw const FormatException('Invalid responsible employees');
    }
    return value.map((item) => _uuid(item, 'responsible employee')).toList();
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 65536) {
        throw const FormatException('Onboarding request is too large');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Expected an object');
    }
    return value;
  }
}
