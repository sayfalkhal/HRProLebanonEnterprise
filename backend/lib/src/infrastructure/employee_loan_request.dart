import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_loans.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeLoanRequest {
  EmployeeLoanRequest(this.store, this.loans);

  final Store store;
  final EmployeeLoans loans;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/loans(?:/($directoryUuid)(?:/(status|payments|history))?)?\$',
    caseSensitive: false,
  );
  static final _collectionRoute = RegExp(
    '/v1/companies/($directoryUuid)/payroll/runs/($directoryUuid)/loan-collections(?:/($directoryUuid)(?:/(approve|reverse))?)?\$',
    caseSensitive: false,
  );

  Future<bool> handle(HttpRequest request) async {
    final collectionMatch = _collectionRoute.matchAsPrefix(request.uri.path);
    if (collectionMatch != null &&
        collectionMatch.end == request.uri.path.length) {
      final company = collectionMatch.group(1)!.toLowerCase();
      final run = collectionMatch.group(2)!.toLowerCase();
      final evidence = collectionMatch.group(3)?.toLowerCase();
      final action = collectionMatch.group(4)?.toLowerCase();
      final token = bearerToken(request);
      final actor = token == null ? null : await store.sessionUser(token);
      if (actor == null) {
        jsonReply(request.response, 401, {'error': 'unauthorized'});
        return true;
      }
      try {
        if (request.method == 'POST' && evidence == null) {
          final body = await _body(request);
          final employee = body['employee_id'];
          final loan = body['loan_id'];
          final installment = body['installment_id'];
          final line = body['line_no'];
          final payment = body['payment_id'];
          final currency = body['currency'];
          final amount = body['amount'];
          final reference = body['evidence_reference'];
          if (employee is! String ||
              loan is! String ||
              installment is! String ||
              line is! int ||
              payment is! String ||
              currency is! String ||
              amount is! String ||
              reference is! String) {
            throw const FormatException('Invalid payroll collection evidence');
          }
          final created = await loans.recordPayrollCollectionEvidence(
            actor: actor,
            company: company,
            employee: employee.toLowerCase(),
            loan: loan.toLowerCase(),
            installment: installment.toLowerCase(),
            run: run,
            lineNumber: line,
            payment: payment.toLowerCase(),
            currency: currency,
            amountMinor: EmployeeLoans.parseMinor(amount),
            evidenceReference: reference,
            operation: operationId(request),
          );
          jsonReply(request.response, 201, {'evidence': created});
          return true;
        }
        if (request.method == 'POST' &&
            evidence != null &&
            action == 'approve') {
          final approved = await loans.approvePayrollCollectionEvidence(
            actor: actor,
            company: company,
            run: run,
            evidence: evidence,
            operation: operationId(request),
          );
          jsonReply(request.response, 200, {'settlement': approved});
          return true;
        }
        if (request.method == 'POST' &&
            evidence != null &&
            action == 'reverse') {
          final body = await _body(request);
          final reason = body['reason'];
          if (reason is! String) {
            throw const FormatException('A reversal reason is required');
          }
          final reversed = await loans.reversePayrollCollection(
            actor: actor,
            company: company,
            run: run,
            evidence: evidence,
            operation: operationId(request),
            reason: reason,
          );
          jsonReply(request.response, 200, {'reversal': reversed});
          return true;
        }
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
      } on OperationDenied {
        jsonReply(request.response, 403, {'error': 'forbidden'});
      } on OperationConflict {
        jsonReply(request.response, 409, {'error': 'payroll_collection_conflict'});
      } on FormatException {
        jsonReply(request.response, 400, {'error': 'invalid_payroll_collection'});
      } on ServerException catch (error) {
        switch (error.code) {
          case '23505' || 'P0409':
            jsonReply(request.response, 409, {'error': 'payroll_collection_conflict'});
          case '23514' || '22023' || '22P02' || '22007':
            jsonReply(request.response, 400, {'error': 'invalid_payroll_collection'});
          default:
            rethrow;
        }
      }
      return true;
    }
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final loan = match.group(3)?.toLowerCase();
    final action = match.group(4)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET' && loan == null) {
        jsonReply(request.response, 200, {
          'loans': await loans.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && loan == null) {
        final body = await _body(request);
        final type = body['loan_type'];
        final currency = body['currency'];
        final amount = body['principal'];
        final count = body['installment_count'];
        if (type is! String || !{'advance', 'loan'}.contains(type)) {
          throw const FormatException('Invalid loan type');
        }
        if (currency is! String || !{'LBP', 'USD'}.contains(currency)) {
          throw const FormatException('Invalid loan currency');
        }
        if (amount is! String) throw const FormatException('Invalid principal');
        final principal = EmployeeLoans.parseMinor(amount);
        if (principal <= BigInt.zero) {
          throw const FormatException('Invalid principal');
        }
        if (count is! int || count < 1 || count > 120) {
          throw const FormatException('Invalid installment count');
        }
        if (BigInt.from(count) > principal) {
          throw const FormatException('Installment amount would be zero');
        }
        final firstDue = _date(body['first_due_on'], 'first due date');
        final purpose = body['purpose'] ?? '';
        if (purpose is! String || purpose.trim().runes.length > 500) {
          throw const FormatException('Invalid purpose');
        }
        final created = await loans.request(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          type: type,
          currency: currency,
          principalMinor: principal,
          installmentCount: count,
          firstDueOn: firstDue,
          purpose: purpose.trim(),
        );
        jsonReply(request.response, 201, {'loan': created});
        return true;
      }
      if (request.method == 'PATCH' && loan != null && action == 'status') {
        final body = await _body(request);
        final status = body['status'];
        if (status is! String || !{'approved', 'rejected'}.contains(status)) {
          throw const FormatException('Invalid loan status');
        }
        final changed = await loans.decide(
          actor: actor,
          company: company,
          employee: employee,
          loan: loan,
          operation: operationId(request),
          version: expectedVersion(request),
          status: status,
        );
        jsonReply(request.response, 200, {'loan': changed});
        return true;
      }
      if (request.method == 'POST' && loan != null && action == 'payments') {
        final body = await _body(request);
        final amount = body['amount'];
        final method = body['method'];
        final reference = body['reference'] ?? '';
        if (amount is! String) {
          throw const FormatException('Invalid payment amount');
        }
        final amountMinor = EmployeeLoans.parseMinor(amount);
        if (amountMinor <= BigInt.zero) {
          throw const FormatException('Invalid payment amount');
        }
        if (method is! String || !{'cash', 'bank', 'other'}.contains(method)) {
          throw const FormatException('Invalid payment method');
        }
        if (reference is! String || reference.trim().runes.length > 160) {
          throw const FormatException('Invalid payment reference');
        }
        final paidOn = _date(body['paid_on'], 'payment date');
        final result = await loans.recordPayment(
          actor: actor,
          company: company,
          employee: employee,
          loan: loan,
          operation: operationId(request),
          version: expectedVersion(request),
          amountMinor: amountMinor,
          paidOn: paidOn,
          method: method,
          reference: reference.trim(),
        );
        jsonReply(request.response, 200, {'loan': result});
        return true;
      }
      if (request.method == 'GET' && loan != null && action == 'history') {
        jsonReply(request.response, 200, {
          'history': await loans.history(
            actor: actor,
            company: company,
            employee: employee,
            loan: loan,
          ),
        });
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_loan'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_loan'});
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
      throw const FormatException('Invalid loan request');
    }
    return body;
  }
}
