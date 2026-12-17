import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_contracts.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeContractRequest {
  EmployeeContractRequest(this.store, this.contracts);

  final Store store;
  final EmployeeContracts contracts;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/contracts(?:/($directoryUuid)(?:/(status|revisions|renewals|approvals))?)?\$',
    caseSensitive: false,
  );
  static const _types = {
    'open_ended',
    'fixed_term',
    'part_time',
    'temporary',
    'consultancy',
    'internship',
  };

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final contract = match.group(3)?.toLowerCase();
    final action = match.group(4);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && contract == null) {
        jsonReply(request.response, 200, {
          'contracts': await contracts.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'GET' &&
          contract != null &&
          action == 'revisions') {
        jsonReply(request.response, 200, {
          'revisions': await contracts.revisions(
            actor: actor,
            company: company,
            employee: employee,
            contract: contract,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && contract == null) {
        final body = await _body(request);
        final type = body['contract_type'];
        if (type is! String || !_types.contains(type)) {
          throw const FormatException('Invalid contract type');
        }
        final starts = _date(body['starts_on'], 'start date');
        final ends = body['ends_on'] == null || body['ends_on'] == ''
            ? null
            : _date(body['ends_on'], 'end date');
        final probation =
            body['probation_ends_on'] == null || body['probation_ends_on'] == ''
            ? null
            : _date(body['probation_ends_on'], 'probation end date');
        final startDate = DateTime.parse(starts);
        if (ends != null && DateTime.parse(ends).isBefore(startDate) ||
            probation != null &&
                DateTime.parse(probation).isBefore(startDate)) {
          throw const FormatException('Invalid contract date order');
        }
        if ((type == 'fixed_term') != (ends != null)) {
          throw const FormatException(
            'Fixed-term contracts require an end date',
          );
        }
        final details = _details(body['details']);
        final created = await contracts.add(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          contractType: type,
          startsOn: starts,
          endsOn: ends,
          probationEndsOn: probation,
          details: details,
        );
        jsonReply(request.response, 201, {'contract': created});
        return true;
      }
      if (request.method == 'POST' &&
          contract != null &&
          action == 'revisions') {
        final body = await _body(request);
        final type = body['revision_type'];
        if (type is! String || !{'amendment', 'appendix'}.contains(type)) {
          throw const FormatException('Invalid contract revision type');
        }
        final effective = _date(body['effective_on'], 'effective date');
        final summary = body['summary'];
        if (summary is! String ||
            summary.trim().isEmpty ||
            summary.trim().length > 500) {
          throw const FormatException('Invalid contract revision summary');
        }
        final revision = await contracts.addRevision(
          actor: actor,
          company: company,
          employee: employee,
          contract: contract,
          operation: operationId(request),
          version: expectedVersion(request),
          revisionType: type,
          effectiveOn: effective,
          summary: summary.trim(),
          details: _details(body['details'], salaryRequired: false),
        );
        jsonReply(request.response, 201, {'revision': revision});
        return true;
      }
      if (request.method == 'POST' &&
          contract != null &&
          action == 'renewals') {
        final body = await _body(request);
        final sourceVersion = body['source_version'];
        if (sourceVersion is! int || sourceVersion < 1) {
          throw const FormatException('Invalid source contract version');
        }
        final starts = _date(body['starts_on'], 'start date');
        final ends = _date(body['ends_on'], 'end date');
        final probation =
            body['probation_ends_on'] == null || body['probation_ends_on'] == ''
            ? null
            : _date(body['probation_ends_on'], 'probation end date');
        if (DateTime.parse(ends).isBefore(DateTime.parse(starts)) ||
            probation != null &&
                DateTime.parse(probation).isBefore(DateTime.parse(starts))) {
          throw const FormatException('Invalid renewal date order');
        }
        final renewed = await contracts.renew(
          actor: actor,
          company: company,
          employee: employee,
          sourceContract: contract,
          operation: operationId(request),
          sourceVersion: sourceVersion,
          employeeVersion: expectedVersion(request),
          startsOn: starts,
          endsOn: ends,
          probationEndsOn: probation,
          details: _details(body['details']),
        );
        jsonReply(request.response, 201, {'contract': renewed});
        return true;
      }
      if (request.method == 'POST' &&
          contract != null &&
          action == 'approvals') {
        final body = await _body(request);
        final decision = body['decision'];
        if (decision == 'submit') {
          final submitted = await contracts.submitForApproval(
            actor: actor,
            company: company,
            employee: employee,
            contract: contract,
            operation: operationId(request),
            version: expectedVersion(request),
          );
          jsonReply(request.response, 201, {'approval': submitted});
          return true;
        }
        if (decision is! String || !{'approve', 'reject'}.contains(decision)) {
          throw const FormatException('Invalid contract approval decision');
        }
        final note = body['note'];
        if (note != null && (note is! String || note.trim().length > 500)) {
          throw const FormatException('Invalid contract approval note');
        }
        if (decision == 'reject' &&
            (note as String?)?.trim().isEmpty != false) {
          throw const FormatException('A rejection note is required');
        }
        final changed = await contracts.decideApproval(
          actor: actor,
          company: company,
          employee: employee,
          contract: contract,
          operation: operationId(request),
          version: expectedVersion(request),
          decision: decision == 'approve' ? 'approved' : 'rejected',
          note: note as String?,
        );
        jsonReply(request.response, 200, {'approval': changed});
        return true;
      }
      if (request.method == 'PATCH' && contract != null && action == 'status') {
        final body = await _body(request);
        final status = body['status'];
        if (status is! String || !{'signed', 'terminated'}.contains(status)) {
          throw const FormatException('Invalid contract status');
        }
        final changed = await contracts.setStatus(
          actor: actor,
          company: company,
          employee: employee,
          contract: contract,
          operation: operationId(request),
          version: expectedVersion(request),
          status: status,
        );
        jsonReply(request.response, 200, {'contract': changed});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_contract'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {'error': 'invalid_contract'});
        default:
          rethrow;
      }
    }
    return true;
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

  Map<String, dynamic> _details(Object? value, {bool salaryRequired = true}) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid contract details');
    }
    String text(String key, int max, {bool required = false}) {
      final raw = value[key] ?? '';
      if (raw is! String ||
          raw.trim().length > max ||
          (required && raw.trim().isEmpty)) {
        throw FormatException('Invalid $key');
      }
      return raw.trim();
    }

    final salary = value['salary_amount'];
    final currency = value['salary_currency'];
    final frequency = value['pay_frequency'];
    final hasSalary = salary != null || currency != null || frequency != null;
    final commissionOnly = frequency == 'commission';
    if ((commissionOnly && (salary != null || currency != null)) ||
        (!commissionOnly && salaryRequired && !hasSalary) ||
        (hasSalary &&
            !commissionOnly &&
            (salary is! String ||
                !RegExp(r'^\d{1,15}(?:\.\d{1,2})?$').hasMatch(salary)))) {
      throw const FormatException('Invalid salary amount');
    }
    if (hasSalary &&
        !commissionOnly &&
        (currency is! String || !{'LBP', 'USD', 'EUR'}.contains(currency))) {
      throw const FormatException('Invalid salary currency');
    }
    if (hasSalary &&
        (frequency is! String ||
            !{
              'monthly',
              'weekly',
              'daily',
              'hourly',
              'commission',
            }.contains(frequency))) {
      throw const FormatException('Invalid pay frequency');
    }
    int? wholeNumber(String key, int maximum) {
      final raw = value[key];
      if (raw == null) return null;
      if (raw is! int || raw < 0 || raw > maximum) {
        throw FormatException('Invalid $key');
      }
      return raw;
    }

    final allowances = value['allowances'] ?? const <dynamic>[];
    if (allowances is! List || allowances.length > 20) {
      throw const FormatException('Invalid allowances');
    }
    final cleanAllowances = <Map<String, String>>[];
    for (final allowance in allowances) {
      if (allowance is! Map<String, dynamic>) {
        throw const FormatException('Invalid allowance');
      }
      final name = allowance['name'];
      final amount = allowance['amount'];
      if (name is! String ||
          name.trim().isEmpty ||
          name.trim().length > 80 ||
          amount is! String ||
          !RegExp(r'^\d{1,15}(?:\.\d{1,2})?$').hasMatch(amount)) {
        throw const FormatException('Invalid allowance');
      }
      cleanAllowances.add({'name': name.trim(), 'amount': amount});
    }
    if (commissionOnly && cleanAllowances.isNotEmpty) {
      throw const FormatException(
        'Commission-only contracts cannot define fixed salary allowances',
      );
    }

    final signed = value['signed'] ?? false;
    if (signed is! bool) throw const FormatException('Invalid signature state');
    final submitForApproval = value['submit_for_approval'] ?? false;
    if (submitForApproval is! bool) {
      throw const FormatException('Invalid approval request state');
    }
    final details = {
      'position_title': text('position_title', 160, required: true),
      'work_location': text('work_location', 240),
      'salary_amount': hasSalary && !commissionOnly ? salary : null,
      'salary_currency': hasSalary && !commissionOnly ? currency : null,
      'pay_frequency': hasSalary ? frequency : null,
      'allowances': cleanAllowances,
      'work_hours_per_week': wholeNumber('work_hours_per_week', 168),
      'annual_leave_days': wholeNumber('annual_leave_days', 366),
      'work_schedule': text('work_schedule', 400),
      'terms': text('terms', 6000),
      'additional_clauses': text('additional_clauses', 4000),
      'signed': signed,
      if (value.containsKey('submit_for_approval'))
        'submit_for_approval': submitForApproval,
    };
    if (utf8.encode(jsonEncode(details)).length > 14000) {
      throw const FormatException('Contract details are too large');
    }
    return details;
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
      throw const FormatException('Invalid contract request');
    }
    return body;
  }
}
