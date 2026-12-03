import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/organization_units.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class OrganizationRequest {
  OrganizationRequest(this.store) : units = OrganizationUnits(store.pool);
  final Store store;
  final OrganizationUnits units;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/organization-units(?:/($directoryUuid))?\$',
    caseSensitive: false,
  );
  static const _kinds = {'department', 'section', 'team', 'cost_center'};
  static final _code = RegExp(r'^[A-Z0-9_-]{2,20}$');

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!;
    final unit = match.group(2);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    final res = request.response;
    if (actor == null) {
      jsonReply(res, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && unit == null) {
        final result = await units.list(actor, company);
        jsonReply(res, 200, {
          'organization_units': result.items,
          'branches': result.branches,
          'can_manage': result.canManage,
        });
        return true;
      }
      final action = switch ((request.method, unit)) {
        ('POST', null) => 'create',
        ('PUT', String()) => 'edit',
        ('DELETE', String()) => 'archive',
        _ => null,
      };
      if (action == null) {
        jsonReply(res, 405, {'error': 'method_not_allowed'});
        return true;
      }
      final operation = operationId(request);
      final values = action == 'archive'
          ? null
          : await _fields(request, allowSubtreeMove: action == 'edit');
      final record = unit == null
          ? await units.create(
              actor: actor,
              company: company,
              operation: operation,
              fields: values!,
            )
          : await units.change(
              actor: actor,
              company: company,
              unit: unit,
              operation: operation,
              version: expectedVersion(request),
              fields: values,
            );
      jsonReply(res, unit == null ? 201 : 200, {'organization_unit': record});
    } on OperationDenied {
      jsonReply(res, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(res, 409, {'error': 'organization_conflict'});
    } on OrganizationSubtreeTooLarge {
      jsonReply(res, 413, {'error': 'organization_subtree_too_large'});
    } on OrganizationSubtreeHasCurrentAssignments {
      jsonReply(res, 409, {
        'error': 'organization_subtree_has_current_assignments',
      });
    } on ServerException catch (error) {
      switch (error.code) {
        case 'P0412':
          jsonReply(res, 409, {
            'error': 'organization_subtree_has_current_assignments',
          });
        case 'P0411':
          jsonReply(res, 409, {'error': 'organization_unit_has_active_employees'});
        case '23505' || 'P0409':
          jsonReply(res, 409, {'error': 'organization_conflict'});
        case '23514' || '22023':
          jsonReply(res, 400, {'error': 'invalid_organization'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<Map<String, dynamic>> _fields(
    HttpRequest request, {
    bool allowSubtreeMove = false,
  }) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      final maxBytes = allowSubtreeMove ? 1024 * 1024 : 4096;
      if (bytes.length + chunk.length > maxBytes) {
        if (allowSubtreeMove) throw const OrganizationSubtreeTooLarge();
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid object');
    }
    String requiredField(String key, int max) {
      final value = data[key];
      if (value is! String ||
          value.trim().isEmpty ||
          value.contains('\u0000') ||
          value.runes.length > max) {
        throw FormatException('Invalid $key');
      }
      return value.trim();
    }

    String? optionalId(String key) {
      final raw = data[key];
      if (raw == null || raw == '') return null;
      if (raw is! String ||
          !RegExp('^$directoryUuid\$', caseSensitive: false).hasMatch(raw)) {
        throw FormatException('Invalid $key');
      }
      return raw;
    }

    final kind = requiredField('kind', 20);
    final code = requiredField('code', 20).toUpperCase();
    if (!_kinds.contains(kind) || !_code.hasMatch(code)) {
      throw const FormatException('Invalid kind or code');
    }
    final fields = <String, dynamic>{
      'kind': kind,
      'code': code,
      'name_ar': requiredField('name_ar', 160),
      'name_en': requiredField('name_en', 160),
      'name_fr': requiredField('name_fr', 160),
      'branch_id': optionalId('branch_id'),
      'parent_id': optionalId('parent_id'),
    };
    if (allowSubtreeMove) {
      fields['_branch_id_provided'] = data.containsKey('branch_id');
      fields['_parent_id_provided'] = data.containsKey('parent_id');
      final hasMoveFields = data.containsKey('source_branch_id') ||
          data.containsKey('subtree_versions');
      if (hasMoveFields &&
          ['source_branch_id', 'branch_id', 'parent_id'].any(
            (key) => data[key] == '',
          )) {
        throw const FormatException('Invalid subtree move identifier');
      }
      if (data.containsKey('source_branch_id')) {
        fields['source_branch_id'] = optionalId('source_branch_id');
      }
      if (data.containsKey('subtree_versions')) {
        final rawVersions = data['subtree_versions'];
        if (rawVersions is! Map<String, dynamic>) {
          throw const FormatException('Invalid subtree versions');
        }
        if (rawVersions.length > 10000) {
          throw const OrganizationSubtreeTooLarge();
        }
        final versions = <String, int>{};
        for (final entry in rawVersions.entries) {
          final rawId = entry.key;
          final rawVersion = entry.value;
          if (!RegExp('^$directoryUuid\$', caseSensitive: false).hasMatch(rawId) ||
              rawVersion is! int ||
              rawVersion < 1) {
            throw const FormatException('Invalid subtree versions');
          }
          final id = rawId.toLowerCase();
          if (versions.containsKey(id)) {
            throw const FormatException('Duplicate subtree version id');
          }
          versions[id] = rawVersion;
        }
        fields['subtree_versions'] = versions;
      }
    }
    return fields;
  }
}
