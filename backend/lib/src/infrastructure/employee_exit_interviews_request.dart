import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_exit_interviews.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeExitInterviewsRequest {
  EmployeeExitInterviewsRequest(this.store, this.interviews);

  final Store store;
  final EmployeeExitInterviews interviews;

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/exit-interviews(?:/($directoryUuid)/versions)?\$',
    caseSensitive: false,
  );
  static const _actions = {'save', 'submit', 'approve', 'reject'};
  static const _answersLimitBytes = 16 * 1024;

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final interview = match.group(3)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.uri.hasQuery) {
        throw const FormatException('Query parameters are unsupported');
      }
      if (request.method == 'GET' && interview == null) {
        jsonReply(
          request.response,
          200,
          await interviews.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        );
        return true;
      }
      if (request.method == 'POST' && interview == null) {
        final body = await _body(request);
        if (body.length != 1 ||
            !body.containsKey('answers') ||
            body['answers'] is! Map<String, dynamic>) {
          throw const FormatException('Invalid exit-interview draft');
        }
        final answers = _answers(body['answers'] as Map<String, dynamic>);
        jsonReply(
          request.response,
          201,
          await interviews.create(
            actor: actor,
            company: company,
            employee: employee,
            operation: operationId(request),
            expectedEmployeeVersion: _initialVersion(request),
            answers: answers,
          ),
        );
        return true;
      }
      if (request.method == 'POST' && interview != null) {
        final body = await _body(request);
        final action = body['action'];
        if (body.keys.any((key) => !{'action', 'answers'}.contains(key)) ||
            action is! String ||
            !_actions.contains(action)) {
          throw const FormatException('Invalid exit-interview action');
        }
        final writesAnswers = action == 'save' || action == 'submit';
        if (writesAnswers != body.containsKey('answers') ||
            writesAnswers && body['answers'] is! Map<String, dynamic>) {
          throw const FormatException('Invalid exit-interview answers');
        }
        final answers = writesAnswers
            ? _answers(body['answers'] as Map<String, dynamic>)
            : null;
        jsonReply(
          request.response,
          200,
          await interviews.revise(
            actor: actor,
            company: company,
            employee: employee,
            interview: interview,
            operation: operationId(request),
            expectedVersion: _expectedVersion(request),
            action: action,
            answers: answers,
          ),
        );
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on FormatException {
      jsonReply(
        request.response,
        400,
        {'error': 'invalid_employee_exit_interview'},
      );
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'exit_interview_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'exit_interview_conflict'});
        case '23503' || '23514' || '22P02' || '22007' || '22008':
          jsonReply(
            request.response,
            400,
            {'error': 'invalid_employee_exit_interview'},
          );
        default:
          rethrow;
      }
    }
    return true;
  }

  int _initialVersion(HttpRequest request) {
    if (request.headers.value('if-match') != '0') {
      throw const FormatException('Invalid initial version');
    }
    return 0;
  }

  int _expectedVersion(HttpRequest request) {
    final value = request.headers.value('if-match');
    if (value == null || !RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(value)) {
      throw const FormatException('Invalid version');
    }
    final parsed = int.tryParse(value);
    if (parsed == null || parsed > 2147483646) {
      throw const FormatException('Invalid version');
    }
    return parsed;
  }

  Map<String, dynamic> _answers(Map<String, dynamic> value) {
    final encoded = utf8.encode(jsonEncode(value));
    if (encoded.length > _answersLimitBytes) {
      throw const FormatException('Exit-interview answers are too large');
    }
    return value;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 20 * 1024) {
        throw const FormatException('Request body is too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('JSON object required');
    }
    return decoded;
  }
}
