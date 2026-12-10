import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_assets.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeAssetRequest {
  EmployeeAssetRequest(this.store, this.assets);

  final Store store;
  final EmployeeAssets assets;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/assets(?:/($directoryUuid)(?:/(status|history))?)?\$',
    caseSensitive: false,
  );
  static const _types = {'equipment', 'accessory', 'uniform', 'other'};

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final asset = match.group(3)?.toLowerCase();
    final action = match.group(4);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && asset == null) {
        jsonReply(request.response, 200, {
          'assets': await assets.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && asset == null) {
        final body = await _body(request);
        final type = body['asset_type'];
        if (type is! String || !_types.contains(type)) {
          throw const FormatException('Invalid asset type');
        }
        final assigned = _date(body['assigned_on'], 'assignment date');
        final expected =
            body['expected_return_on'] == null ||
                body['expected_return_on'] == ''
            ? null
            : _date(body['expected_return_on'], 'expected return date');
        if (expected != null && expected.compareTo(assigned) < 0) {
          throw const FormatException('Invalid return date');
        }
        final created = await assets.assign(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          assetType: type,
          assignedOn: assigned,
          expectedReturnOn: expected,
          details: _details(body['details']),
        );
        jsonReply(request.response, 201, {'asset': created});
        return true;
      }
      if (request.method == 'PATCH' && asset != null && action == 'status') {
        final body = await _body(request);
        final status = body['status'];
        if (status is! String ||
            !{'returned', 'lost', 'damaged'}.contains(status)) {
          throw const FormatException('Invalid asset status');
        }
        final note = body['note'] ?? '';
        if (note is! String || note.trim().runes.length > 1000) {
          throw const FormatException('Invalid asset note');
        }
        final changed = await assets.closeAssignment(
          actor: actor,
          company: company,
          employee: employee,
          asset: asset,
          operation: operationId(request),
          version: expectedVersion(request),
          status: status,
          note: note.trim(),
        );
        jsonReply(request.response, 200, {'asset': changed});
        return true;
      }
      if (request.method == 'GET' && asset != null && action == 'history') {
        jsonReply(request.response, 200, {
          'history': await assets.history(
            actor: actor,
            company: company,
            employee: employee,
            asset: asset,
          ),
        });
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_asset'});
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_asset'});
    }
    return true;
  }

  Map<String, dynamic> _details(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid asset details');
    }
    String field(String key, int max, {bool required = false}) {
      final raw = value[key] ?? '';
      if (raw is! String ||
          raw.trim().runes.length > max ||
          (required && raw.trim().isEmpty)) {
        throw FormatException('Invalid $key');
      }
      return raw.trim();
    }

    return {
      'name': field('name', 160, required: true),
      'asset_tag': field('asset_tag', 80),
      'serial_number': field('serial_number', 120),
      'model': field('model', 120),
      'note': field('note', 1000),
    };
  }

  String _date(Object? value, String name) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw FormatException('Invalid $name');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw FormatException('Invalid $name');
    }
    return value;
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
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Invalid asset request');
    }
    return body;
  }
}
