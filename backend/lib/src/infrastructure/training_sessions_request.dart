import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/store.dart';
import '../data/training_sessions.dart';
import 'directory_input.dart';

final class TrainingSessionsRequest {
  TrainingSessionsRequest(this.store, this.sessions);

  final Store store;
  final TrainingSessions sessions;
  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/training/sessions(?:/($directoryUuid))?$',
    caseSensitive: false,
  );
  static const _modes = {'in_person', 'remote', 'hybrid'};
  static const _createStatuses = {'draft', 'scheduled'};
  static const _updateStatuses = {
    'draft', 'scheduled', 'cancelled', 'completed',
  };
  static const _fields = {
    'course_id', 'branch_id', 'delivery_mode', 'location',
    'starts_at', 'ends_at', 'capacity', 'status',
  };

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final id = match.group(2)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && id == null) {
        if (request.uri.queryParametersAll.keys.any((key) => key != 'branch_id') ||
            (request.uri.queryParametersAll['branch_id']?.length ?? 0) > 1) {
          throw const FormatException('Unknown session query');
        }
        final branchValue = request.uri.queryParameters['branch_id'];
        final branch = branchValue == null ? null : _uuid(branchValue, 'branch_id');
        jsonReply(
          request.response,
          200,
          await sessions.list(actor: actor, company: company, branch: branch),
        );
        return true;
      }
      if (request.method == 'POST' && id == null) {
        _noQuery(request);
        final fields = await _parseFields(await _body(request), create: true);
        final result = await sessions.create(
          actor: actor,
          company: company,
          operation: operationId(request),
          fields: fields,
        );
        jsonReply(request.response, 201, result);
        return true;
      }
      if (request.method == 'PATCH' && id != null) {
        _noQuery(request);
        final fields = await _parseFields(await _body(request), create: false);
        final result = await sessions.update(
          actor: actor,
          company: company,
          id: id,
          version: expectedVersion(request),
          operation: operationId(request),
          fields: fields,
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'training_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_training_request'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0002' || 'P0409':
          jsonReply(request.response, 409, {'error': 'training_conflict'});
        case '23503' || '23505' || '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_training_request'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<Map<String, dynamic>> _parseFields(
    Map<String, dynamic> body, {
    required bool create,
  }) async {
    if (body.keys.toSet().difference(_fields).isNotEmpty ||
        body.keys.toSet().length != _fields.length ||
        !body.keys.toSet().containsAll(_fields)) {
      throw const FormatException('Session fields must be explicit and complete');
    }
    final status = _text(body, 'status', 16);
    if (!(create ? _createStatuses : _updateStatuses).contains(status)) {
      throw const FormatException('Invalid session status');
    }
    final startsAt = _timestamp(body['starts_at'], 'starts_at');
    final endsAt = _timestamp(body['ends_at'], 'ends_at');
    if (!endsAt.isAfter(startsAt)) {
      throw const FormatException('Invalid session time range');
    }
    final capacityValue = body['capacity'];
    final capacity = capacityValue == null
        ? null
        : _integer(capacityValue, 'capacity', minimum: 1, maximum: 100000);
    return {
      'course_id': _uuid(body['course_id'], 'course_id'),
      'branch_id': body['branch_id'] == null
          ? null
          : _uuid(body['branch_id'], 'branch_id'),
      'delivery_mode': _enum(body['delivery_mode'], _modes, 'delivery_mode'),
      'location': _optionalText(body['location'], 'location', 500),
      'starts_at': startsAt.toUtc().toIso8601String(),
      'ends_at': endsAt.toUtc().toIso8601String(),
      'capacity': capacity,
      'status': status,
    };
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid training request');
    }
    return value;
  }

  String _uuid(Object? value, String key) {
    if (value is! String ||
        !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value.toLowerCase();
  }

  String _text(Object? value, String key, int maximum) {
    if (value is! String ||
        value.contains('\u0000') ||
        value.trim().isEmpty ||
        value.trim().runes.length > maximum) {
      throw FormatException('Invalid $key');
    }
    return value.trim();
  }

  String? _optionalText(Object? value, String key, int maximum) {
    if (value == null) return null;
    if (value is! String ||
        value.contains('\u0000') ||
        value.trim().runes.length > maximum) {
      throw FormatException('Invalid $key');
    }
    return value.trim();
  }

  String _enum(Object? value, Set<String> allowed, String key) {
    final parsed = _text(value, key, 40);
    if (!allowed.contains(parsed)) throw FormatException('Invalid $key');
    return parsed;
  }

  int _integer(
    Object? value,
    String key, {
    required int minimum,
    required int maximum,
  }) {
    if (value is! int || value < minimum || value > maximum) {
      throw FormatException('Invalid $key');
    }
    return value;
  }

  DateTime _timestamp(Object? value, String key) {
    if (value is! String) {
      throw FormatException('Invalid $key');
    }
    final match = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?(Z|[+-]\d{2}:\d{2})$',
      caseSensitive: false,
    ).firstMatch(value);
    if (match == null) throw FormatException('Invalid $key');
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6)!);
    if (year < 1) throw FormatException('Invalid $key');
    final wallTime = DateTime.utc(year, month, day, hour, minute, second);
    if (wallTime.year != year || wallTime.month != month || wallTime.day != day ||
        wallTime.hour != hour || wallTime.minute != minute || wallTime.second != second) {
      throw FormatException('Invalid $key');
    }
    final zone = match.group(8)!;
    if (zone.toUpperCase() != 'Z') {
      final offsetHours = int.parse(zone.substring(1, 3));
      final offsetMinutes = int.parse(zone.substring(4, 6));
      if (offsetHours > 14 || offsetMinutes > 59 ||
          (offsetHours == 14 && offsetMinutes != 0)) {
        throw FormatException('Invalid $key');
      }
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null) throw FormatException('Invalid $key');
    return parsed;
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query not supported');
  }
}
