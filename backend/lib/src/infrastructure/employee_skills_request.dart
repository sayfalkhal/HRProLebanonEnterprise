import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_skills.dart';
import '../data/store.dart';
import 'directory_input.dart';

/// HTTP boundary for the company-scoped employee skills catalog and history.
/// Authorization and branch scope are enforced again by [EmployeeSkills].
final class EmployeeSkillsRequest {
  EmployeeSkillsRequest(this.store, this.skills);

  final Store store;
  final EmployeeSkills skills;

  static final _catalogRoute = RegExp(
    '^/v1/companies/($directoryUuid)/employee-skills'
    '(?:/(assignments|($directoryUuid)(?:/(levels)(?:/($directoryUuid))?)?))?\$',
    caseSensitive: false,
  );
  static final _employeeRoute = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)'
    '/skills(?:/(history))?\$',
    caseSensitive: false,
  );
  static final _key = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');

  Future<bool> handle(HttpRequest request) async {
    final catalog = _catalogRoute.matchAsPrefix(request.uri.path);
    final employee = _employeeRoute.matchAsPrefix(request.uri.path);
    if ((catalog == null || catalog.end != request.uri.path.length) &&
        (employee == null || employee.end != request.uri.path.length)) {
      return false;
    }

    final company = (catalog?.group(1) ?? employee!.group(1)!).toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }

    try {
      if (catalog != null) {
        await _handleCatalog(request, actor, company, catalog);
      } else {
        await _handleEmployee(request, actor, company, employee!);
      }
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_skill_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_employee_skill'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'employee_skill_conflict'});
        case '23503' || '23514' || '22P02' || '22007' || '22023':
          jsonReply(request.response, 400, {'error': 'invalid_employee_skill'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<void> _handleCatalog(
    HttpRequest request,
    String actor,
    String company,
    RegExpMatch match,
  ) async {
    final action = match.group(2);
    final skill = match.group(3)?.toLowerCase();
    final levelsPath = match.group(4) == 'levels';
    final level = match.group(5)?.toLowerCase();

    if (request.method == 'GET' && action != 'assignments' && skill == null) {
      final query = _query(request, const {'query', 'include_archived'});
      final result = await skills.listCatalog(
        actor: actor,
        company: company,
        query: _textQuery(query['query']),
        includeArchived: _boolQuery(query['include_archived'], defaultValue: false),
      );
      jsonReply(request.response, 200, result);
      return;
    }

    if (request.method == 'GET' && action == 'assignments') {
      final query = _query(request, const {
        'employee_id', 'skill_id', 'branch_id', 'query', 'limit', 'offset',
      });
      final result = await skills.searchAssignments(
        actor: actor,
        company: company,
        employee: _uuidQuery(query['employee_id'], 'employee_id'),
        skillId: _uuidQuery(query['skill_id'], 'skill_id'),
        branch: _uuidQuery(query['branch_id'], 'branch_id'),
        query: _textQuery(query['query']),
        limit: _pageValue(query['limit'], fallback: 100, maximum: 200),
        offset: _pageValue(query['offset'], fallback: 0, maximum: 100000),
      );
      jsonReply(request.response, 200, result);
      return;
    }

    if (skill == null && request.method == 'POST' && action == null) {
      _noQuery(request);
      final fields = await _body(request);
      _expectKeys(fields, const {
        'skill_key', 'name_ar', 'name_en', 'name_fr',
      });
      jsonReply(request.response, 201, await skills.createSkill(
        actor: actor,
        company: company,
        operation: operationId(request),
        skillKey: _keyValue(fields['skill_key'], 'skill_key'),
        nameAr: _label(fields['name_ar'], 'name_ar'),
        nameEn: _label(fields['name_en'], 'name_en'),
        nameFr: _label(fields['name_fr'], 'name_fr'),
      ));
      return;
    }

    if (skill != null && level == null && !levelsPath &&
        request.method == 'PATCH') {
      _noQuery(request);
      final fields = await _body(request);
      _expectAllowedKeys(fields, const {
        'skill_key', 'name_ar', 'name_en', 'name_fr', 'archive',
      });
      final skillKey = fields.containsKey('skill_key')
          ? _keyValue(fields['skill_key'], 'skill_key') : null;
      final nameAr = fields.containsKey('name_ar')
          ? _label(fields['name_ar'], 'name_ar') : null;
      final nameEn = fields.containsKey('name_en')
          ? _label(fields['name_en'], 'name_en') : null;
      final nameFr = fields.containsKey('name_fr')
          ? _label(fields['name_fr'], 'name_fr') : null;
      final archive = _optionalBool(fields, 'archive');
      if (archive == true && (skillKey != null || nameAr != null ||
          nameEn != null || nameFr != null)) {
        throw const FormatException('Archive cannot include field edits.');
      }
      if (skillKey == null && nameAr == null && nameEn == null &&
          nameFr == null && archive != true) {
        throw const FormatException('No skill update fields were supplied.');
      }
      jsonReply(request.response, 200, await skills.updateSkill(
        actor: actor,
        company: company,
        operation: operationId(request),
        skillId: skill,
        version: expectedVersion(request),
        skillKey: skillKey,
        nameAr: nameAr,
        nameEn: nameEn,
        nameFr: nameFr,
        archive: archive ?? false,
      ));
      return;
    }

    if (skill != null && level == null && levelsPath &&
        request.method == 'POST') {
      _noQuery(request);
      final fields = await _body(request);
      _expectKeys(fields, const {'level_key', 'label'});
      jsonReply(request.response, 201, await skills.createLevel(
        actor: actor,
        company: company,
        operation: operationId(request),
        skillId: skill,
        levelKey: _keyValue(fields['level_key'], 'level_key'),
        label: _label(fields['label'], 'label'),
      ));
      return;
    }

    if (skill != null && level != null && levelsPath &&
        request.method == 'PATCH') {
      _noQuery(request);
      final fields = await _body(request);
      _expectAllowedKeys(fields, const {'level_key', 'label', 'archive'});
      final levelKey = fields.containsKey('level_key')
          ? _keyValue(fields['level_key'], 'level_key') : null;
      final label = fields.containsKey('label')
          ? _label(fields['label'], 'label') : null;
      final archive = _optionalBool(fields, 'archive');
      if (archive == true && (levelKey != null || label != null)) {
        throw const FormatException('Archive cannot include field edits.');
      }
      if (levelKey == null && label == null && archive != true) {
        throw const FormatException('No level update fields were supplied.');
      }
      jsonReply(request.response, 200, await skills.updateLevel(
        actor: actor,
        company: company,
        operation: operationId(request),
        skillId: skill,
        levelId: level,
        version: expectedVersion(request),
        levelKey: levelKey,
        label: label,
        archive: archive ?? false,
      ));
      return;
    }

    jsonReply(request.response, 405, {'error': 'method_not_allowed'});
  }

  Future<void> _handleEmployee(
    HttpRequest request,
    String actor,
    String company,
    RegExpMatch match,
  ) async {
    final employee = match.group(2)!.toLowerCase();
    final history = match.group(3) == 'history';
    if (request.method == 'GET' && history) {
      final query = _query(request, const {'skill_id', 'limit', 'offset'});
      final result = await skills.history(
        actor: actor,
        company: company,
        employee: employee,
        skillId: _uuidQuery(query['skill_id'], 'skill_id'),
        limit: _pageValue(query['limit'], fallback: 100, maximum: 500),
        offset: _pageValue(query['offset'], fallback: 0, maximum: 100000),
      );
      jsonReply(request.response, 200, result);
      return;
    }
    if (request.method == 'GET' && !history) {
      final query = _query(request, const {'skill_id', 'limit', 'offset'});
      final result = await skills.searchAssignments(
        actor: actor,
        company: company,
        employee: employee,
        skillId: _uuidQuery(query['skill_id'], 'skill_id'),
        limit: _pageValue(query['limit'], fallback: 100, maximum: 200),
        offset: _pageValue(query['offset'], fallback: 0, maximum: 100000),
      );
      jsonReply(request.response, 200, result);
      return;
    }
    if (request.method == 'POST' && !history) {
      _noQuery(request);
      final fields = await _body(request);
      _expectKeys(fields, const {'skill_id', 'level_id'});
      final skillId = _uuid(fields['skill_id'], 'skill_id');
      final levelId = fields['level_id'] == null
          ? null : _uuid(fields['level_id'], 'level_id');
      // A null level_id requests removal: the data layer marks the current
      // assignment inactive and appends a removal event; it is not unassessed.
      jsonReply(request.response, 200, await skills.setAssignment(
        actor: actor,
        company: company,
        employee: employee,
        skillId: skillId,
        levelId: levelId,
        expectedVersion: _assignmentVersion(request),
        operation: operationId(request),
      ));
      return;
    }
    jsonReply(request.response, 405, {'error': 'method_not_allowed'});
  }

  Map<String, String?> _query(HttpRequest request, Set<String> allowed) {
    final all = request.uri.queryParametersAll;
    if (all.keys.any((key) => !allowed.contains(key)) ||
        all.values.any((values) => values.length != 1)) {
      throw const FormatException('Unsupported or repeated skill filter.');
    }
    return {for (final key in allowed) key: request.uri.queryParameters[key]};
  }

  String? _textQuery(String? raw) {
    if (raw == null) return null;
    if (raw.contains('\u0000')) throw const FormatException('Invalid query.');
    final value = raw.trim();
    if (value.runes.length > 160 || utf8.encode(value).length > 160) {
      throw const FormatException('Query is too long.');
    }
    return value.isEmpty ? null : value;
  }

  String? _uuidQuery(String? raw, String name) =>
      raw == null ? null : _uuid(raw, name);

  String _uuid(Object? value, String name) {
    if (value is! String ||
        !RegExp('^$directoryUuid\$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $name.');
    }
    return value.toLowerCase();
  }

  String _keyValue(Object? value, String name) {
    if (value is! String || value != value.trim() || value != value.toLowerCase() ||
        !_key.hasMatch(value)) {
      throw FormatException('Invalid $name.');
    }
    return value;
  }

  String _label(Object? value, String name) {
    if (value is! String || value.contains('\u0000')) {
      throw FormatException('Invalid $name.');
    }
    final normalized = value.trim();
    if (normalized.isEmpty || normalized.runes.length > 160) {
      throw FormatException('Invalid $name.');
    }
    return normalized;
  }

  bool _boolQuery(String? raw, {required bool defaultValue}) {
    if (raw == null) return defaultValue;
    if (raw == 'true') return true;
    if (raw == 'false') return false;
    throw const FormatException('Invalid boolean filter.');
  }

  bool? _optionalBool(Map<String, dynamic> fields, String key) {
    if (!fields.containsKey(key)) return null;
    final value = fields[key];
    if (value is! bool) throw FormatException('Invalid $key.');
    return value;
  }

  int _pageValue(String? raw, {required int fallback, required int maximum}) {
    if (raw == null) return fallback;
    if (!RegExp(r'^(0|[1-9][0-9]{0,5})$').hasMatch(raw)) {
      throw const FormatException('Invalid pagination value.');
    }
    final value = int.tryParse(raw);
    if (value == null || value > maximum || (fallback == 100 && value < 1)) {
      throw const FormatException('Pagination value is out of range.');
    }
    return value;
  }

  int _assignmentVersion(HttpRequest request) {
    final value = int.tryParse(request.headers.value('if-match') ?? '');
    if (value == null || value < 0 || value > 2147483647) {
      throw const FormatException('Invalid assignment version.');
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Skill request is too large.');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Skill object is required.');
    }
    return decoded;
  }

  void _expectKeys(Map<String, dynamic> fields, Set<String> expected) {
    if (fields.keys.toSet().difference(expected).isNotEmpty ||
        expected.difference(fields.keys.toSet()).isNotEmpty) {
      throw const FormatException('Unexpected skill fields.');
    }
  }

  void _expectAllowedKeys(Map<String, dynamic> fields, Set<String> allowed) {
    if (fields.isEmpty || fields.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unexpected skill fields.');
    }
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query unsupported.');
  }
}
