import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/store.dart';
import '../data/training_results.dart';
import 'directory_input.dart';

final class TrainingResultsRequest {
  TrainingResultsRequest(this.store, this.results);

  final Store store;
  final TrainingResults results;

  static final _sessionResults = RegExp(
    '^/v1/companies/($directoryUuid)/training/sessions/($directoryUuid)/results$',
    caseSensitive: false,
  );
  static final _registrationResult = RegExp(
    '^/v1/companies/($directoryUuid)/training/registrations/($directoryUuid)/result$',
    caseSensitive: false,
  );
  static final _resultChange = RegExp(
    '^/v1/companies/($directoryUuid)/training/results/($directoryUuid)/(attendance|follow-up|review)$',
    caseSensitive: false,
  );

  static const _createFields = {
    'attendance_status',
    'completion_status',
    'result',
    'certificate_document_id',
    'certificate_expires_on',
    'follow_up',
    'follow_up_due_on',
    'follow_up_status',
  };
  static const _attendanceFields = {
    'attendance_status',
    'completion_status',
    'result',
    'certificate_document_id',
    'certificate_expires_on',
  };
  static const _followUpFields = {
    'follow_up',
    'follow_up_due_on',
    'follow_up_status',
  };
  static const _attendanceStatuses = {
    'not_recorded', 'present', 'absent', 'excused',
  };
  static const _completionStatuses = {
    'pending', 'completed', 'not_completed',
  };
  static const _followUpStatuses = {
    'not_required', 'open', 'completed', 'cancelled',
  };
  static const _reviewStatuses = {'approved', 'rejected'};

  Future<bool> handle(HttpRequest request) async {
    final sessionMatch = _sessionResults.matchAsPrefix(request.uri.path);
    final registrationMatch = _registrationResult.matchAsPrefix(
      request.uri.path,
    );
    final resultMatch = _resultChange.matchAsPrefix(request.uri.path);
    if ((sessionMatch == null || sessionMatch.end != request.uri.path.length) &&
        (registrationMatch == null ||
            registrationMatch.end != request.uri.path.length) &&
        (resultMatch == null || resultMatch.end != request.uri.path.length)) {
      return false;
    }

    final company = (sessionMatch ?? registrationMatch ?? resultMatch)!
        .group(1)!
        .toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }

    try {
      if (sessionMatch != null &&
          sessionMatch.end == request.uri.path.length &&
          request.method == 'GET') {
        _noQuery(request);
        jsonReply(
          request.response,
          200,
          await results.list(
            actor: actor,
            company: company,
            session: sessionMatch.group(2)!.toLowerCase(),
          ),
        );
        return true;
      }

      if (registrationMatch != null &&
          registrationMatch.end == request.uri.path.length &&
          request.method == 'POST') {
        _noQuery(request);
        final fields = _parseCreate(await _body(request));
        final response = await results.create(
          actor: actor,
          company: company,
          registration: registrationMatch.group(2)!.toLowerCase(),
          operation: operationId(request),
          fields: fields,
        );
        jsonReply(request.response, 201, response);
        return true;
      }

      if (resultMatch != null &&
          resultMatch.end == request.uri.path.length &&
          request.method == 'PATCH') {
        _noQuery(request);
        final id = resultMatch.group(2)!.toLowerCase();
        final change = resultMatch.group(3)!.toLowerCase();
        final fields = await _body(request);
        final version = expectedVersion(request);
        final operation = operationId(request);
        final response = switch (change) {
          'attendance' => await results.recordAttendance(
            actor: actor,
            company: company,
            id: id,
            version: version,
            operation: operation,
            fields: _parseAttendance(fields),
          ),
          'follow-up' => await results.updateFollowUp(
            actor: actor,
            company: company,
            id: id,
            version: version,
            operation: operation,
            fields: _parseFollowUp(fields),
          ),
          'review' => await results.review(
            actor: actor,
            company: company,
            id: id,
            version: version,
            operation: operation,
            status: _parseReview(fields),
          ),
          _ => throw const FormatException('Invalid result operation'),
        };
        jsonReply(request.response, 200, response);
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
        case 'P0002' || 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'training_conflict'});
        case '23503' || '23514' || '22023' || '22P02' || '22007' || '22001':
          jsonReply(request.response, 400, {'error': 'invalid_training_request'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Map<String, dynamic> _parseCreate(Map<String, dynamic> body) {
    _exactKeys(body, _createFields);
    return {
      'attendance_status': _enum(
        body['attendance_status'], _attendanceStatuses, 'attendance_status',
      ),
      'completion_status': _enum(
        body['completion_status'], _completionStatuses, 'completion_status',
      ),
      'result': _object(body['result'], 'result'),
      'certificate_document_id': _optionalUuid(
        body['certificate_document_id'], 'certificate_document_id',
      ),
      'certificate_expires_on': _date(
        body['certificate_expires_on'], 'certificate_expires_on',
      ),
      'follow_up': _object(body['follow_up'], 'follow_up'),
      'follow_up_due_on': _date(body['follow_up_due_on'], 'follow_up_due_on'),
      'follow_up_status': _enum(
        body['follow_up_status'], _followUpStatuses, 'follow_up_status',
      ),
    };
  }

  Map<String, dynamic> _parseAttendance(Map<String, dynamic> body) {
    _exactKeys(body, _attendanceFields);
    final attendanceStatus = _enum(
      body['attendance_status'], _attendanceStatuses, 'attendance_status',
    );
    if (attendanceStatus == 'not_recorded') {
      throw const FormatException('Attendance must be recorded');
    }
    return {
      'attendance_status': attendanceStatus,
      'completion_status': _enum(
        body['completion_status'], _completionStatuses, 'completion_status',
      ),
      'result': _object(body['result'], 'result'),
      'certificate_document_id': _optionalUuid(
        body['certificate_document_id'], 'certificate_document_id',
      ),
      'certificate_expires_on': _date(
        body['certificate_expires_on'], 'certificate_expires_on',
      ),
    };
  }

  Map<String, dynamic> _parseFollowUp(Map<String, dynamic> body) {
    _exactKeys(body, _followUpFields);
    return {
      'follow_up': _object(body['follow_up'], 'follow_up'),
      'follow_up_due_on': _date(body['follow_up_due_on'], 'follow_up_due_on'),
      'follow_up_status': _enum(
        body['follow_up_status'], _followUpStatuses, 'follow_up_status',
      ),
    };
  }

  String _parseReview(Map<String, dynamic> body) {
    _exactKeys(body, const {'status'});
    return _enum(body['status'], _reviewStatuses, 'status');
  }

  void _exactKeys(Map<String, dynamic> body, Set<String> expected) {
    if (body.keys.toSet().difference(expected).isNotEmpty ||
        body.keys.toSet().length != expected.length ||
        !body.keys.toSet().containsAll(expected)) {
      throw const FormatException('Training result fields must be explicit');
    }
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 32768) {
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

  Map<String, dynamic>? _object(Object? value, String key) {
    if (value == null) return null;
    if (value is! Map<String, dynamic>) {
      throw FormatException('Invalid $key');
    }
    if (utf8.encode(jsonEncode(value)).length > 8160) {
      throw FormatException('Invalid $key');
    }
    return value;
  }

  String? _optionalUuid(Object? value, String key) =>
      value == null ? null : _uuid(value, key);

  String _uuid(Object? value, String key) {
    if (value is! String ||
        !RegExp('^$directoryUuid$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value.toLowerCase();
  }

  String? _date(Object? value, String key) {
    if (value == null) return null;
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    final year = int.parse(value.substring(0, 4));
    final month = int.parse(value.substring(5, 7));
    final day = int.parse(value.substring(8, 10));
    if (year < 1) throw FormatException('Invalid $key');
    final parsed = DateTime.utc(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      throw FormatException('Invalid $key');
    }
    return value;
  }

  String _enum(Object? value, Set<String> allowed, String key) {
    if (value is! String || !allowed.contains(value)) {
      throw FormatException('Invalid $key');
    }
    return value;
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Unexpected query');
  }
}
