import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_groups.dart';
import '../data/store.dart';
import 'directory_input.dart';

/// Company-scoped employee group catalog and dated membership history API.
final class EmployeeGroupRequest {
  EmployeeGroupRequest(this.store)
    : operations = IdempotentOperations(store.pool),
      groups = EmployeeGroups(store.pool);

  final Store store;
  final IdempotentOperations operations;
  final EmployeeGroups groups;

  static const _groupFields =
      'id::text,company_id::text,code,name_ar,name_en,name_fr,version,archived_at IS NOT NULL AS archived';
  static const _assignmentFields = '''
    id::text,company_id::text,employee_id::text,employee_group_id::text,
    group_code AS code,group_name_ar AS name_ar,group_name_en AS name_en,
    group_name_fr AS name_fr,membership_active,effective_from::text,
    employee_version,created_by::text,created_at::text
  ''';
  static final _catalogRoute = RegExp(
    '^/v1/companies/($directoryUuid)/employee-groups(?:/($directoryUuid))?$',
    caseSensitive: false,
  );
  static final _historyRoute = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/employee-groups$',
    caseSensitive: false,
  );
  static final _code = RegExp(r'^[A-Z0-9_-]{2,20}$');

  Future<bool> handle(HttpRequest request) async {
    final catalog = _catalogRoute.firstMatch(request.uri.path);
    final history = _historyRoute.firstMatch(request.uri.path);
    final match = catalog ?? history;
    if (match == null || match.end != request.uri.path.length) return false;
    final actor = await _actor(request);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    if (catalog != null) {
      await _handleCatalog(request, actor, catalog);
    } else {
      await _handleHistory(request, actor, history!);
    }
    return true;
  }

  Future<void> _handleCatalog(
    HttpRequest request,
    String actor,
    RegExpMatch match,
  ) async {
    final company = match.group(1)!.toLowerCase();
    final group = match.group(2)?.toLowerCase();
    try {
      if (request.method == 'GET' && group == null) {
        final result = await _list(actor, company);
        jsonReply(request.response, 200, {
          'employee_groups': result.items,
          'can_manage': result.canManage,
        });
        return;
      }
      if ((group == null && request.method != 'POST') ||
          (group != null && request.method != 'PUT' && request.method != 'DELETE')) {
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return;
      }
      final fields = request.method == 'DELETE' ? null : await _fields(request);
      final record = group == null
          ? await _create(
              actor: actor,
              company: company,
              operation: operationId(request),
              fields: fields!,
            )
          : await _change(
              actor: actor,
              company: company,
              group: group,
              operation: operationId(request),
              version: expectedVersion(request),
              fields: fields,
            );
      jsonReply(request.response, group == null ? 201 : 200, {
        'employee_group': record,
      });
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_employee_group'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_group_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_group_conflict'});
        case '23514' || '22023' || '22P02':
          jsonReply(request.response, 400, {'error': 'invalid_employee_group'});
        default:
          rethrow;
      }
    }
  }

  Future<void> _handleHistory(
    HttpRequest request,
    String actor,
    RegExpMatch match,
  ) async {
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    try {
      if (request.method == 'GET') {
        jsonReply(request.response, 200, {
          'assignments': await _history(actor, company, employee),
        });
        return;
      }
      if (request.method != 'POST') {
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return;
      }
      final body = await _body(request);
      _expectKeys(body, const {
        'employee_group_id',
        'membership_active',
        'effective_from',
      });
      final group = body['employee_group_id'];
      if (group is! String || !_uuid.hasMatch(group)) {
        throw const FormatException('Invalid employee group ID');
      }
      final active = body['membership_active'];
      if (active is! bool) throw const FormatException('Invalid membership state');
      final assignment = await _assign(
        actor: actor,
        company: company,
        employee: employee,
        group: group.toLowerCase(),
        active: active,
        operation: operationId(request),
        version: expectedVersion(request),
        effectiveFrom: _date(body['effective_from']),
      );
      jsonReply(request.response, 201, {'assignment': assignment});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_employee_group_assignment'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_employee_group_assignment'});
        default:
          rethrow;
      }
    }
  }

  Future<({List<Map<String, dynamic>> items, bool canManage})> _list(
    String actor,
    String company,
  ) => groups.list(actor, company);

  Future<Map<String, dynamic>> _create({
    required String actor,
    required String company,
    required String operation,
    required Map<String, String> fields,
  }) => groups.create(
    actor: actor,
    company: company,
    operation: operation,
    fields: fields,
  );

  Future<Map<String, dynamic>> _change({
    required String actor,
    required String company,
    required String group,
    required String operation,
    required int version,
    Map<String, String>? fields,
  }) => groups.change(
    actor: actor,
    company: company,
    employeeGroup: group,
    operation: operation,
    version: version,
    fields: fields,
  );

  Future<List<Map<String, dynamic>>> _history(
    String actor,
    String company,
    String employee,
  ) => groups.history(actor: actor, company: company, employee: employee);

  Future<Map<String, dynamic>> _assign({
    required String actor,
    required String company,
    required String employee,
    required String group,
    required bool active,
    required String operation,
    required int version,
    required String effectiveFrom,
  }) => groups.setMembership(
    actor: actor,
    company: company,
    employee: employee,
    employeeGroup: group,
    active: active,
    operation: operation,
    version: version,
    effectiveFrom: effectiveFrom,
  );

  Future<void> _audit(
    Session tx,
    String actor,
    String company,
    String entity,
    String action,
    Object? before,
    Object? after,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'action': action,
        'details': jsonEncode({'entity_id': entity, 'before': before, 'after': after}),
      },
    );
  }

  Future<void> _setActor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<String?> _actor(HttpRequest request) async {
    final token = bearerToken(request);
    return token == null ? null : store.sessionUser(token);
  }

  Future<Map<String, String>> _fields(HttpRequest request) async {
    final body = await _body(request);
    _expectKeys(body, const {'code', 'name_ar', 'name_en', 'name_fr'});
    String text(String key) {
      final value = body[key];
      if (value is! String || value.trim().isEmpty || value.contains('\u0000') ||
          value.runes.length > 160) {
        throw FormatException('Invalid $key');
      }
      return value.trim();
    }
    final code = text('code').toUpperCase();
    if (!_code.hasMatch(code)) throw const FormatException('Invalid code');
    return {
      'code': code,
      'name_ar': text('name_ar'),
      'name_en': text('name_en'),
      'name_fr': text('name_fr'),
    };
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) throw const FormatException('Invalid request');
    return body;
  }

  void _expectKeys(Map<String, dynamic> body, Set<String> expected) {
    if (body.keys.toSet().difference(expected).isNotEmpty ||
        expected.difference(body.keys.toSet()).isNotEmpty) {
      throw const FormatException('Unexpected request fields');
    }
  }

  String _date(Object? value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const FormatException('Invalid effective date');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Invalid effective date');
    }
    return value;
  }

  static final _uuid = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
    caseSensitive: false,
  );
}
