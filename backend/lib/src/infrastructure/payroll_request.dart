import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/payroll_calculator.dart';
import '../data/payroll_runs.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class PayrollRequest {
  PayrollRequest(this.store, this.payroll);

  final Store store;
  final PayrollRuns payroll;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/payroll/periods(?:/($directoryUuid)/runs(?:/($directoryUuid)(?:/(calculate|recalculate|transition|attendance|commissions|bonuses|incentives|custom-earnings|approved-legal-deductions|custom-deductions|revalidate|corrections|payment|accounting-export)(?:/($directoryUuid)/decision)?)?)?)?\$',
    caseSensitive: false,
  );
  static final _nightAllowanceRoute = RegExp(
    '^/v1/companies/($directoryUuid)/payroll/night-shift-allowance-policies\$',
    caseSensitive: false,
  );
  static final _nssfDeductionPolicyRoute = RegExp(
    '^/v1/companies/($directoryUuid)/payroll/nssf-deduction-policies\$',
    caseSensitive: false,
  );
  static final _incomeTaxPolicyRoute = RegExp(
    '^/v1/companies/($directoryUuid)/payroll/income-tax-policies\$',
    caseSensitive: false,
  );
  static final _taxFxRateRoute = RegExp(
    '^/v1/companies/($directoryUuid)/payroll/income-tax-fx-rates\$',
    caseSensitive: false,
  );
  static final _absenceDeductionRoute = RegExp(
    '^/v1/companies/($directoryUuid)/payroll/absence-deduction-policies\$',
    caseSensitive: false,
  );
  static final _latenessDeductionRoute = RegExp(
    '^/v1/companies/($directoryUuid)/payroll/lateness-deduction-policies\$',
    caseSensitive: false,
  );
  static final _earlyDepartureDeductionRoute = RegExp(
    '^/v1/companies/($directoryUuid)/payroll/early-departure-deduction-policies\$',
    caseSensitive: false,
  );
  static const _frequencies = {
    'weekly',
    'biweekly',
    'semimonthly',
    'monthly',
    '28_to_27',
    'custom',
  };

  Future<bool> handle(HttpRequest request) async {
    final incomeTaxMatch = _incomeTaxPolicyRoute.matchAsPrefix(
      request.uri.path,
    );
    if (incomeTaxMatch != null &&
        incomeTaxMatch.end == request.uri.path.length) {
      return _handleIncomeTaxPolicies(
        request,
        incomeTaxMatch.group(1)!.toLowerCase(),
      );
    }
    final taxFxMatch = _taxFxRateRoute.matchAsPrefix(request.uri.path);
    if (taxFxMatch != null && taxFxMatch.end == request.uri.path.length) {
      return _handlePayrollTaxFxRates(
        request,
        taxFxMatch.group(1)!.toLowerCase(),
      );
    }
    final nssfMatch = _nssfDeductionPolicyRoute.matchAsPrefix(request.uri.path);
    if (nssfMatch != null && nssfMatch.end == request.uri.path.length) {
      return _handleNssfDeductionPolicies(
        request,
        nssfMatch.group(1)!.toLowerCase(),
      );
    }
    final earlyDepartureMatch = _earlyDepartureDeductionRoute.matchAsPrefix(
      request.uri.path,
    );
    if (earlyDepartureMatch != null &&
        earlyDepartureMatch.end == request.uri.path.length) {
      return _handleEarlyDepartureDeductionPolicies(
        request,
        earlyDepartureMatch.group(1)!.toLowerCase(),
      );
    }
    final latenessMatch = _latenessDeductionRoute.matchAsPrefix(
      request.uri.path,
    );
    if (latenessMatch != null && latenessMatch.end == request.uri.path.length) {
      return _handleLatenessDeductionPolicies(
        request,
        latenessMatch.group(1)!.toLowerCase(),
      );
    }
    final absenceMatch = _absenceDeductionRoute.matchAsPrefix(request.uri.path);
    if (absenceMatch != null && absenceMatch.end == request.uri.path.length) {
      return _handleAbsenceDeductionPolicies(
        request,
        absenceMatch.group(1)!.toLowerCase(),
      );
    }
    final nightAllowanceMatch = _nightAllowanceRoute.matchAsPrefix(
      request.uri.path,
    );
    if (nightAllowanceMatch != null &&
        nightAllowanceMatch.end == request.uri.path.length) {
      return _handleNightAllowancePolicies(
        request,
        nightAllowanceMatch.group(1)!.toLowerCase(),
      );
    }
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final periodId = match.group(2)?.toLowerCase();
    final runId = match.group(3)?.toLowerCase();
    final action = match.group(4);
    final correctionId = match.group(5)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (periodId == null && request.method == 'GET') {
        final rawOffset = request.uri.queryParameters['offset'];
        final rawLimit = request.uri.queryParameters['limit'];
        final offset = rawOffset == null ? 0 : int.tryParse(rawOffset);
        final limit = rawLimit == null ? 50 : int.tryParse(rawLimit);
        if (offset == null ||
            offset < 0 ||
            limit == null ||
            limit < 1 ||
            limit > 100) {
          throw const FormatException('Invalid payroll history page');
        }
        jsonReply(request.response, 200, {
          'periods': await payroll.periods(
            actor: actor,
            company: company,
            offset: offset,
            limit: limit,
          ),
        });
        return true;
      }
      if (periodId == null && request.method == 'POST') {
        final body = await _body(request);
        final name = body['name'];
        final frequency = body['frequency'];
        final prorationBasis = body['salary_proration_basis'];
        if (name is! String ||
            name.trim().isEmpty ||
            name.trim().length > 100 ||
            name.contains('\u0000') ||
            frequency is! String ||
            !_frequencies.contains(frequency) ||
            (prorationBasis != null &&
                !{
                  'calendar_day',
                  'scheduled_work_day',
                }.contains(prorationBasis))) {
          throw const FormatException('Invalid payroll period');
        }
        final starts = _date(body['starts_on']);
        final ends = _date(body['ends_on']);
        if (ends.compareTo(starts) < 0) {
          throw const FormatException('Invalid payroll date range');
        }
        final period = await payroll.createPeriod(
          actor: actor,
          company: company,
          operation: operationId(request),
          name: name.trim(),
          frequency: frequency,
          startsOn: starts,
          endsOn: ends,
          salaryProrationBasis: prorationBasis as String?,
        );
        jsonReply(request.response, 201, {'period': period});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'accounting-export' &&
          request.method == 'GET') {
        final result = await payroll.downloadAccountingExport(
          actor: actor,
          company: company,
          run: runId,
        );
        jsonReply(request.response, 200, {'export': result});
        return true;
      }
      if (periodId != null && request.method == 'GET') {
        if (runId != null) {
          jsonReply(request.response, 200, {
            'details': await payroll.runDetails(
              actor: actor,
              company: company,
              period: periodId,
              run: runId,
            ),
          });
          return true;
        }
        jsonReply(request.response, 200, {
          'runs': await payroll.runs(
            actor: actor,
            company: company,
            period: periodId,
          ),
        });
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'attendance' &&
          request.method == 'POST') {
        final result = await payroll.importAttendance(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'import': result});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'commissions' &&
          request.method == 'POST') {
        final body = await _body(request);
        final rawEntries = body['commissions'];
        if (rawEntries is! List ||
            rawEntries.isEmpty ||
            rawEntries.length > 500) {
          throw const FormatException('Provide between 1 and 500 commissions');
        }
        final commissions = <Map<String, String>>[];
        for (final raw in rawEntries) {
          if (raw is! Map<String, dynamic>) {
            throw const FormatException('Invalid commission entry');
          }
          final employee = raw['employee_id'];
          final currency = raw['currency'];
          final amount = raw['amount_minor'];
          final reference = raw['external_reference'];
          if (employee is! String ||
              !RegExp(directoryUuid).hasMatch(employee) ||
              currency is! String ||
              !RegExp(r'^[A-Za-z]{3}$').hasMatch(currency) ||
              amount is! String ||
              !RegExp(r'^[0-9]{1,19}$').hasMatch(amount) ||
              (reference != null && reference is! String)) {
            throw const FormatException('Invalid commission entry');
          }
          final parsedAmount = BigInt.parse(amount);
          if (parsedAmount <= BigInt.zero ||
              parsedAmount > BigInt.parse('9223372036854775807') ||
              (reference is String &&
                  (reference.trim().isEmpty ||
                      reference.trim().length > 120 ||
                      reference.contains(
                        RegExp(r'[\x00-\x1f\x7f]'),
                      )))) {
            throw const FormatException(
              'Invalid commission amount or reference',
            );
          }
          commissions.add({
            'employee_id': employee.toLowerCase(),
            'currency': currency.toUpperCase(),
            'amount_minor': parsedAmount.toString(),
            if (reference is String) 'external_reference': reference.trim(),
          });
        }
        final result = await payroll.importCommissions(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          commissions: commissions,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'import': result});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'bonuses' &&
          request.method == 'POST') {
        final body = await _body(request);
        final rawEntries = body['bonuses'];
        if (rawEntries is! List ||
            rawEntries.isEmpty ||
            rawEntries.length > 500) {
          throw const FormatException('Provide between 1 and 500 bonuses');
        }
        final bonuses = <Map<String, String>>[];
        for (final raw in rawEntries) {
          if (raw is! Map<String, dynamic>) {
            throw const FormatException('Invalid bonus entry');
          }
          final employee = raw['employee_id'];
          final currency = raw['currency'];
          final amount = raw['amount_minor'];
          final reason = raw['reason'];
          if (employee is! String ||
              !RegExp(directoryUuid).hasMatch(employee) ||
              currency is! String ||
              !RegExp(r'^[A-Za-z]{3}$').hasMatch(currency) ||
              amount is! String ||
              !RegExp(r'^[0-9]{1,19}$').hasMatch(amount) ||
              reason is! String) {
            throw const FormatException('Invalid bonus entry');
          }
          final parsedAmount = BigInt.parse(amount);
          final trimmedReason = reason.trim();
          if (parsedAmount <= BigInt.zero ||
              parsedAmount > BigInt.parse('9223372036854775807') ||
              trimmedReason.isEmpty ||
              trimmedReason.length > 500 ||
              trimmedReason.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
            throw const FormatException('Invalid bonus amount or reason');
          }
          bonuses.add({
            'employee_id': employee.toLowerCase(),
            'currency': currency.toUpperCase(),
            'amount_minor': parsedAmount.toString(),
            'reason': trimmedReason,
          });
        }
        final result = await payroll.importBonuses(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          bonuses: bonuses,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'import': result});
        return true;
      }

      if (periodId != null &&
          runId != null &&
          action == 'incentives' &&
          request.method == 'POST') {
        final body = await _body(request);
        final rawEntries = body['incentives'];
        if (rawEntries is! List ||
            rawEntries.isEmpty ||
            rawEntries.length > 500) {
          throw const FormatException('Provide between 1 and 500 incentives');
        }
        final incentives = <Map<String, String>>[];
        for (final raw in rawEntries) {
          if (raw is! Map<String, dynamic>) {
            throw const FormatException('Invalid incentive entry');
          }
          final employee = raw['employee_id'];
          final currency = raw['currency'];
          final amount = raw['amount_minor'];
          final reason = raw['reason'];
          if (employee is! String ||
              !RegExp(directoryUuid).hasMatch(employee) ||
              currency is! String ||
              !RegExp(r'^[A-Za-z]{3}$').hasMatch(currency) ||
              amount is! String ||
              !RegExp(r'^[0-9]{1,19}$').hasMatch(amount) ||
              reason is! String) {
            throw const FormatException('Invalid incentive entry');
          }
          final parsedAmount = BigInt.parse(amount);
          final trimmedReason = reason.trim();
          if (parsedAmount <= BigInt.zero ||
              parsedAmount > BigInt.parse('9223372036854775807') ||
              trimmedReason.isEmpty ||
              trimmedReason.length > 500 ||
              trimmedReason.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
            throw const FormatException('Invalid incentive amount or reason');
          }
          incentives.add({
            'employee_id': employee.toLowerCase(),
            'currency': currency.toUpperCase(),
            'amount_minor': parsedAmount.toString(),
            'reason': trimmedReason,
          });
        }
        final result = await payroll.importIncentives(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          incentives: incentives,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'import': result});
        return true;
      }

      if (periodId != null &&
          runId != null &&
          action == 'custom-earnings' &&
          request.method == 'POST') {
        final body = await _body(request);
        final rawEntries = body['earnings'];
        if (rawEntries is! List ||
            rawEntries.isEmpty ||
            rawEntries.length > 500) {
          throw const FormatException('Provide between 1 and 500 earnings');
        }
        final earnings = <Map<String, String>>[];
        for (final raw in rawEntries) {
          if (raw is! Map<String, dynamic>) {
            throw const FormatException('Invalid earning entry');
          }
          final employee = raw['employee_id'];
          final currency = raw['currency'];
          final amount = raw['amount_minor'];
          final earningName = raw['earning_name'];
          final reason = raw['reason'];
          if (employee is! String ||
              !RegExp(directoryUuid).hasMatch(employee) ||
              currency is! String ||
              !RegExp(r'^[A-Za-z]{3}$').hasMatch(currency) ||
              amount is! String ||
              !RegExp(r'^[0-9]{1,19}$').hasMatch(amount) ||
              earningName is! String ||
              earningName.trim().isEmpty ||
              earningName.trim().length > 100 ||
              earningName.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
              reason is! String) {
            throw const FormatException('Invalid earning entry');
          }
          final parsedAmount = BigInt.parse(amount);
          final trimmedReason = reason.trim();
          if (parsedAmount <= BigInt.zero ||
              parsedAmount > BigInt.parse('9223372036854775807') ||
              trimmedReason.isEmpty ||
              trimmedReason.length > 500 ||
              trimmedReason.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
            throw const FormatException('Invalid earning amount or reason');
          }
          earnings.add({
            'employee_id': employee.toLowerCase(),
            'earning_name': earningName.trim(),
            'currency': currency.toUpperCase(),
            'amount_minor': parsedAmount.toString(),
            'reason': trimmedReason,
          });
        }
        final result = await payroll.importCustomEarnings(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          earnings: earnings,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'import': result});
        return true;
      }

      if (periodId != null &&
          runId != null &&
          action == 'revalidate' &&
          request.method == 'POST') {
        await _body(request);
        final run = await payroll.createValidationRetry(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          operation: operationId(request),
        );
        jsonReply(request.response, 201, {'run': run});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'approved-legal-deductions' &&
          request.method == 'POST') {
        final body = await _body(request);
        final rawEntries = body['deductions'];
        if (rawEntries is! List ||
            rawEntries.isEmpty ||
            rawEntries.length > 500) {
          throw const FormatException(
            'Provide between 1 and 500 approved legal deductions',
          );
        }
        final deductions = <Map<String, String>>[];
        for (final raw in rawEntries) {
          if (raw is! Map<String, dynamic>) {
            throw const FormatException('Invalid approved legal deduction');
          }
          final employee = raw['employee_id'];
          final name = raw['deduction_name'];
          final currency = raw['currency'];
          final amount = raw['amount_minor'];
          final reason = raw['reason'];
          final legalBasis = raw['legal_basis'];
          final approvalReference = raw['approval_reference'];
          final sourceUrl = raw['legal_source_url'];
          final reviewedOn = raw['legal_reviewed_on'];
          final parsedUrl = sourceUrl is String
              ? _httpsUri(sourceUrl, maxLength: 2000)
              : null;
          if (employee is! String ||
              !RegExp(directoryUuid).hasMatch(employee) ||
              name is! String ||
              name.trim().isEmpty ||
              name.trim().length > 100 ||
              name.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
              currency is! String ||
              !RegExp(r'^[A-Za-z]{3}$').hasMatch(currency) ||
              amount is! String ||
              !RegExp(r'^[0-9]{1,19}$').hasMatch(amount) ||
              reason is! String ||
              legalBasis is! String ||
              approvalReference is! String ||
              sourceUrl is! String ||
              parsedUrl == null ||
              reviewedOn is! String ||
              !_isValidDate(reviewedOn)) {
            throw const FormatException('Invalid approved legal deduction');
          }
          final parsedAmount = BigInt.parse(amount);
          final trimmedReason = reason.trim();
          final trimmedBasis = legalBasis.trim();
          final trimmedApproval = approvalReference.trim();
          if (parsedAmount <= BigInt.zero ||
              parsedAmount > BigInt.parse('9223372036854775807') ||
              trimmedReason.isEmpty ||
              trimmedReason.length > 500 ||
              trimmedBasis.isEmpty ||
              trimmedBasis.length > 500 ||
              trimmedApproval.isEmpty ||
              trimmedApproval.length > 200 ||
              [
                trimmedReason,
                trimmedBasis,
                trimmedApproval,
              ].any((value) => value.contains(RegExp(r'[\x00-\x1f\x7f]')))) {
            throw const FormatException(
              'Legal deduction amount and approval evidence are required',
            );
          }
          deductions.add({
            'employee_id': employee.toLowerCase(),
            'deduction_name': name.trim(),
            'currency': currency.toUpperCase(),
            'amount_minor': parsedAmount.toString(),
            'reason': trimmedReason,
            'legal_basis': trimmedBasis,
            'approval_reference': trimmedApproval,
            'legal_source_url': parsedUrl.toString(),
            'legal_reviewed_on': reviewedOn,
          });
        }
        final result = await payroll.importApprovedLegalDeductions(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          deductions: deductions,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'import': result});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'custom-deductions' &&
          request.method == 'POST') {
        final body = await _body(request);
        final rawEntries = body['deductions'];
        if (rawEntries is! List ||
            rawEntries.isEmpty ||
            rawEntries.length > 500) {
          throw const FormatException('Provide between 1 and 500 deductions');
        }
        final deductions = <Map<String, String>>[];
        for (final raw in rawEntries) {
          if (raw is! Map<String, dynamic>) {
            throw const FormatException('Invalid custom deduction');
          }
          final employee = raw['employee_id'];
          final name = raw['deduction_name'];
          final currency = raw['currency'];
          final amount = raw['amount_minor'];
          final reason = raw['reason'];
          final approvalReference = raw['approval_reference'];
          if (employee is! String ||
              !RegExp(directoryUuid).hasMatch(employee) ||
              name is! String ||
              name.trim().isEmpty ||
              name.trim().length > 100 ||
              name.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
              currency is! String ||
              !RegExp(r'^[A-Za-z]{3}$').hasMatch(currency) ||
              amount is! String ||
              !RegExp(r'^[0-9]{1,19}$').hasMatch(amount) ||
              reason is! String ||
              approvalReference is! String) {
            throw const FormatException('Invalid custom deduction');
          }
          final parsedAmount = BigInt.parse(amount);
          final trimmedReason = reason.trim();
          final trimmedApproval = approvalReference.trim();
          if (parsedAmount <= BigInt.zero ||
              parsedAmount > BigInt.parse('9223372036854775807') ||
              trimmedReason.isEmpty ||
              trimmedReason.length > 500 ||
              trimmedApproval.isEmpty ||
              trimmedApproval.length > 200 ||
              [
                trimmedReason,
                trimmedApproval,
              ].any((value) => value.contains(RegExp(r'[\x00-\x1f\x7f]')))) {
            throw const FormatException(
              'Custom deduction amount, reason and approval reference are required',
            );
          }
          deductions.add({
            'employee_id': employee.toLowerCase(),
            'deduction_name': name.trim(),
            'currency': currency.toUpperCase(),
            'amount_minor': parsedAmount.toString(),
            'reason': trimmedReason,
            'approval_reference': trimmedApproval,
          });
        }
        final result = await payroll.importCustomDeductions(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          deductions: deductions,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'import': result});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'corrections' &&
          correctionId == null &&
          request.method == 'POST') {
        final body = await _body(request);
        final reason = body['reason'];
        if (reason is! String ||
            reason.trim().isEmpty ||
            reason.trim().length > 2000) {
          throw const FormatException('A correction reason is required');
        }
        final correction = await payroll.requestCorrection(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          reason: reason,
          operation: operationId(request),
        );
        jsonReply(request.response, 201, {'correction': correction});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'payment' &&
          request.method == 'POST') {
        final body = await _body(request);
        final rawPayments = body['payments'];
        if (rawPayments is! List ||
            rawPayments.isEmpty ||
            rawPayments.length > 10) {
          throw const FormatException('Invalid payroll payment entries');
        }
        final payments = <Map<String, Object?>>[];
        for (final raw in rawPayments) {
          if (raw is! Map<String, dynamic>) {
            throw const FormatException('Invalid payroll payment entry');
          }
          final currency = raw['currency'];
          final amount = raw['amount_minor'];
          final method = raw['method'];
          final paidOn = raw['paid_on'];
          final reference = raw['reference'] ?? '';
          if (currency is! String ||
              amount is! String ||
              !RegExp(r'^\d{1,19}$').hasMatch(amount) ||
              int.tryParse(amount) == null ||
              BigInt.parse(amount) > BigInt.parse('9223372036854775807') ||
              method is! String ||
              !{'cash', 'bank_transfer', 'cheque', 'other'}.contains(method) ||
              paidOn is! String ||
              reference is! String ||
              reference.length > 200 ||
              reference.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
            throw const FormatException('Invalid payroll payment entry');
          }
          payments.add({
            'currency': currency,
            'amount_minor': int.parse(amount),
            'method': method,
            'paid_on': _date(paidOn),
            'reference': reference,
          });
        }
        final result = await payroll.recordPayment(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          operation: operationId(request),
          payments: payments,
        );
        jsonReply(request.response, 200, {'payment': result});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'accounting-export' &&
          request.method == 'POST') {
        await _body(request);
        final result = await payroll.exportAccounting(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'export': result});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'corrections' &&
          correctionId != null &&
          request.method == 'POST') {
        final body = await _body(request);
        final decision = body['decision'];
        if (decision is! String ||
            !{'approved', 'rejected'}.contains(decision)) {
          throw const FormatException('Invalid correction decision');
        }
        final result = await payroll.decideCorrection(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          correction: correctionId,
          decision: decision,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'correction': result});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'transition' &&
          request.method == 'POST') {
        final body = await _body(request);
        final targetStatus = body['status'];
        if (targetStatus is! String ||
            !{'review', 'approval', 'locked'}.contains(targetStatus)) {
          throw const FormatException('Invalid payroll status');
        }
        final result = await payroll.transitionRun(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          targetStatus: targetStatus,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'transition': result});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'recalculate' &&
          request.method == 'POST') {
        final body = await _body(request);
        final rawIds = body['employee_ids'];
        if (rawIds is! List ||
            rawIds.isEmpty ||
            rawIds.length > 100 ||
            rawIds.any(
              (id) =>
                  id is! String ||
                  !RegExp(
                    '^$directoryUuid\$',
                    caseSensitive: false,
                  ).hasMatch(id),
            ) ||
            rawIds.toSet().length != rawIds.length) {
          throw const FormatException('Invalid payroll employee selection');
        }
        final result = await payroll.calculateDraftRun(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          operation: operationId(request),
          employeeIds: rawIds.cast<String>(),
        );
        jsonReply(request.response, 200, {'calculation': result});
        return true;
      }
      if (periodId != null &&
          runId != null &&
          action == 'calculate' &&
          request.method == 'POST') {
        final result = await payroll.calculateDraftRun(
          actor: actor,
          company: company,
          period: periodId,
          run: runId,
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'calculation': result});
        return true;
      }
      if (periodId != null &&
          runId == null &&
          action == null &&
          request.method == 'POST') {
        final run = await payroll.createDraftRun(
          actor: actor,
          company: company,
          period: periodId,
          operation: operationId(request),
        );
        jsonReply(request.response, 201, {'run': run});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'payroll_conflict'});
    } on PayrollPeriodUnsupported {
      jsonReply(request.response, 409, {'error': 'unsupported_payroll_period'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505':
          jsonReply(request.response, 409, {'error': 'payroll_duplicate'});
        case 'P0409':
          jsonReply(request.response, 409, {'error': 'payroll_conflict'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {
            'error': 'invalid_payroll_request',
          });
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    }
    return true;
  }

  Future<bool> _handleIncomeTaxPolicies(
    HttpRequest request,
    String company,
  ) async {
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        final policies = await payroll.payrollIncomeTaxPolicies(
          actor: actor,
          company: company,
        );
        jsonReply(request.response, 200, {'policies': policies});
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final rawCodes = body['eligible_earning_codes'];
        final rawExemptCodes = body['exempt_earning_codes'];
        final rawBrackets = body['annual_brackets'];
        final reference = body['legal_reference'];
        final sourceUrl = body['legal_source_url'];
        final personal = body['annual_personal_deduction_lbp_minor'];
        final spouse = body['annual_spouse_deduction_lbp_minor'];
        final child = body['annual_child_deduction_lbp_minor'];
        final daily = body['daily_deduction_per_worked_day_lbp_minor'];
        final pieceworkRate = body['piecework_rate_basis_points'];
        if (rawCodes is! List ||
            rawCodes.isEmpty ||
            rawCodes.length > 80 ||
            rawCodes.any(
              (code) =>
                  code is! String ||
                  !RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(code),
            ) ||
            rawExemptCodes is! List ||
            rawExemptCodes.length > 80 ||
            rawExemptCodes.any(
              (code) =>
                  code is! String ||
                  !RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(code),
            ) ||
            rawBrackets is! List ||
            rawBrackets.isEmpty ||
            rawBrackets.length > 20 ||
            rawBrackets.any((bracket) {
              if (bracket is! Map<String, dynamic>) return true;
              final upper = bracket['annual_upper_bound_minor'];
              final rate = bracket['rate_basis_points'];
              return (upper != null && upper is! int) || rate is! int;
            }) ||
            personal is! int ||
            spouse is! int ||
            child is! int ||
            daily is! int ||
            (pieceworkRate != null && pieceworkRate is! int) ||
            (pieceworkRate is int &&
                (pieceworkRate < 0 || pieceworkRate > 10000)) ||
            reference is! String ||
            sourceUrl is! String) {
          throw const FormatException('Invalid income tax policy');
        }
        final codes = rawCodes.cast<String>().toSet().toList()..sort();
        final exemptCodes = rawExemptCodes.cast<String>().toSet().toList()
          ..sort();
        final brackets = [
          for (final item in rawBrackets.cast<Map<String, dynamic>>())
            LebanonPayrollTaxBracket(
              annualUpperBoundMinor: item['annual_upper_bound_minor'] as int?,
              rateBasisPoints: item['rate_basis_points'] as int,
            ),
        ];
        final legalUri = _httpsUri(sourceUrl);
        if (codes.length != rawCodes.length ||
            exemptCodes.length != rawExemptCodes.length ||
            codes.toSet().intersection(exemptCodes.toSet()).isNotEmpty ||
            !validLebanonPayrollTaxBrackets(brackets) ||
            reference.trim().isEmpty ||
            reference.trim().length > 240 ||
            legalUri == null) {
          throw const FormatException('Invalid income tax policy');
        }
        final policy = await payroll.configurePayrollIncomeTaxPolicy(
          actor: actor,
          company: company,
          operation: operationId(request),
          effectiveFrom: _date(body['effective_from']),
          eligibleEarningCodes: codes,
          exemptEarningCodes: exemptCodes,
          annualBrackets: brackets,
          annualPersonalDeductionLbpMinor: personal,
          annualSpouseDeductionLbpMinor: spouse,
          annualChildDeductionLbpMinor: child,
          dailyDeductionPerWorkedDayLbpMinor: daily,
          pieceworkRateBasisPoints: pieceworkRate as int?,
          legalReference: reference.trim(),
          legalSourceUrl: sourceUrl.trim(),
          legalReviewedOn: _date(body['legal_reviewed_on']),
        );
        jsonReply(request.response, 201, {'policy': policy});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505':
          jsonReply(request.response, 409, {'error': 'payroll_duplicate'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {
            'error': 'invalid_payroll_request',
          });
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    } on ArgumentError {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    }
    return true;
  }

  Future<bool> _handlePayrollTaxFxRates(
    HttpRequest request,
    String company,
  ) async {
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        final taxMonth = _date(request.uri.queryParameters['tax_month']);
        if (!taxMonth.endsWith('-01')) {
          throw const FormatException('Tax month must start on day one');
        }
        final rates = await payroll.payrollTaxFxRates(
          actor: actor,
          company: company,
          taxMonth: taxMonth,
        );
        jsonReply(request.response, 200, {'rates': rates});
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final rawCurrency = body['currency'];
        final rawNumerator = body['lbp_per_currency_unit_numerator'];
        final rawDenominator = body['lbp_per_currency_unit_denominator'];
        final reference = body['rate_source_reference'];
        final sourceUrl = body['rate_source_url'];
        int? parsePositiveInt(Object? value) {
          final parsed = value is int
              ? value
              : value is String && RegExp(r'^\d{1,19}$').hasMatch(value)
              ? int.tryParse(value)
              : null;
          return parsed != null && parsed > 0 ? parsed : null;
        }

        if (rawCurrency is! String ||
            !RegExp(r'^[A-Za-z]{3}$').hasMatch(rawCurrency) ||
            reference is! String ||
            sourceUrl is! String) {
          throw const FormatException('Invalid tax FX rate');
        }
        final numerator = parsePositiveInt(rawNumerator);
        final denominator = parsePositiveInt(rawDenominator);
        final url = _httpsUri(sourceUrl);
        if (rawCurrency.toUpperCase() == 'LBP' ||
            numerator == null ||
            denominator == null ||
            reference.trim().isEmpty ||
            reference.trim().length > 240 ||
            url == null) {
          throw const FormatException('Invalid tax FX rate');
        }
        final month = _date(body['tax_month']);
        if (!month.endsWith('-01')) {
          throw const FormatException('Tax month must start on day one');
        }
        final rate = await payroll.configurePayrollTaxFxRate(
          actor: actor,
          company: company,
          operation: operationId(request),
          taxMonth: month,
          currency: rawCurrency.toUpperCase(),
          lbpPerCurrencyUnitNumerator: numerator,
          lbpPerCurrencyUnitDenominator: denominator,
          sourceReference: reference.trim(),
          sourceUrl: sourceUrl.trim(),
          reviewedOn: _date(body['reviewed_on']),
        );
        jsonReply(request.response, 201, {'rate': rate});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505':
          jsonReply(request.response, 409, {'error': 'payroll_duplicate'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {
            'error': 'invalid_payroll_request',
          });
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    } on ArgumentError {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    }
    return true;
  }

  Future<bool> _handleNssfDeductionPolicies(
    HttpRequest request,
    String company,
  ) async {
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        jsonReply(request.response, 200, {
          'policies': await payroll.nssfDeductionPolicies(
            actor: actor,
            company: company,
          ),
        });
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final currency = body['currency'];
        final rate = body['employee_rate_basis_points'];
        final employerRate = body['employer_rate_basis_points'];
        final cap = body['wage_base_cap'];
        final codes = body['eligible_earning_codes'];
        final reference = body['legal_reference'];
        final sourceUrl = body['legal_source_url'];
        if (currency is! String ||
            !RegExp(r'^[A-Za-z]{3}$').hasMatch(currency) ||
            rate is! int ||
            (employerRate != null && employerRate is! int) ||
            (employerRate is int &&
                (employerRate < 0 || employerRate > 10000)) ||
            (cap != null && cap is! String) ||
            codes is! List ||
            codes.isEmpty ||
            codes.length > 80 ||
            codes.any(
              (code) =>
                  code is! String ||
                  !RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(code),
            ) ||
            reference is! String ||
            sourceUrl is! String) {
          throw const FormatException('Invalid NSSF policy');
        }
        final eligibleCodes = codes.cast<String>().toSet().toList()..sort();
        final legalUri = _httpsUri(sourceUrl);
        if (eligibleCodes.length != codes.length ||
            reference.trim().isEmpty ||
            reference.trim().length > 240 ||
            legalUri == null) {
          throw const FormatException('Invalid NSSF policy source');
        }
        final capMinor = cap is String
            ? PayrollLine.parseMinorUnits(cap)
            : null;
        final policy = await payroll.configureNssfDeductionPolicy(
          actor: actor,
          company: company,
          operation: operationId(request),
          effectiveFrom: _date(body['effective_from']),
          currency: currency.toUpperCase(),
          employeeRateBasisPoints: rate,
          employerRateBasisPoints: employerRate as int?,
          wageBaseCapMinor: capMinor,
          eligibleEarningCodes: eligibleCodes,
          legalReference: reference.trim(),
          legalSourceUrl: sourceUrl.trim(),
          legalReviewedOn: _date(body['legal_reviewed_on']),
        );
        jsonReply(request.response, 201, {'policy': policy});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'payroll_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505':
          jsonReply(request.response, 409, {'error': 'payroll_duplicate'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {
            'error': 'invalid_payroll_request',
          });
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    } on ArgumentError {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    }
    return true;
  }

  Future<bool> _handleNightAllowancePolicies(
    HttpRequest request,
    String company,
  ) async {
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        jsonReply(request.response, 200, {
          'policies': await payroll.nightShiftAllowancePolicies(
            actor: actor,
            company: company,
          ),
        });
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final effectiveFrom = _date(body['effective_from']);
        final lbpText = body['lbp_per_hour'];
        final usdText = body['usd_per_hour'];
        if (lbpText is! String || usdText is! String) {
          throw const FormatException('Currency rates must be decimal text');
        }
        final lbpMinor = PayrollLine.parseMinorUnits(lbpText);
        final usdMinor = PayrollLine.parseMinorUnits(usdText);
        if (lbpMinor == 0 && usdMinor == 0) {
          throw const FormatException('At least one currency rate is required');
        }
        final policy = await payroll.configureNightShiftAllowancePolicy(
          actor: actor,
          company: company,
          operation: operationId(request),
          effectiveFrom: effectiveFrom,
          lbpMinorPerHour: lbpMinor,
          usdMinorPerHour: usdMinor,
        );
        jsonReply(request.response, 201, {'policy': policy});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'payroll_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505':
          jsonReply(request.response, 409, {'error': 'payroll_duplicate'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {
            'error': 'invalid_payroll_request',
          });
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    }
    return true;
  }

  Future<bool> _handleAbsenceDeductionPolicies(
    HttpRequest request,
    String company,
  ) async {
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        jsonReply(request.response, 200, {
          'policies': await payroll.absenceDeductionPolicies(
            actor: actor,
            company: company,
          ),
        });
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final effectiveFrom = _date(body['effective_from']);
        final basis = switch (body['basis']) {
          'scheduled_workday' => AbsenceDeductionBasis.scheduledWorkday,
          'calendar_day' => AbsenceDeductionBasis.calendarDay,
          _ => throw const FormatException('Invalid absence deduction basis'),
        };
        final policy = await payroll.configureAbsenceDeductionPolicy(
          actor: actor,
          company: company,
          operation: operationId(request),
          effectiveFrom: effectiveFrom,
          basis: basis,
        );
        jsonReply(request.response, 201, {'policy': policy});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'payroll_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505':
          jsonReply(request.response, 409, {'error': 'payroll_duplicate'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {
            'error': 'invalid_payroll_request',
          });
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    }
    return true;
  }

  Future<bool> _handleEarlyDepartureDeductionPolicies(
    HttpRequest request,
    String company,
  ) async {
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        jsonReply(request.response, 200, {
          'policies': await payroll.earlyDepartureDeductionPolicies(
            actor: actor,
            company: company,
          ),
        });
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final policy = await payroll.configureEarlyDepartureDeductionPolicy(
          actor: actor,
          company: company,
          operation: operationId(request),
          effectiveFrom: _date(body['effective_from']),
        );
        jsonReply(request.response, 201, {'policy': policy});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'payroll_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505':
          jsonReply(request.response, 409, {'error': 'payroll_duplicate'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {
            'error': 'invalid_payroll_request',
          });
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    }
    return true;
  }

  Future<bool> _handleLatenessDeductionPolicies(
    HttpRequest request,
    String company,
  ) async {
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        jsonReply(request.response, 200, {
          'policies': await payroll.latenessDeductionPolicies(
            actor: actor,
            company: company,
          ),
        });
        return true;
      }
      if (request.method == 'POST') {
        final body = await _body(request);
        final policy = await payroll.configureLatenessDeductionPolicy(
          actor: actor,
          company: company,
          operation: operationId(request),
          effectiveFrom: _date(body['effective_from']),
        );
        jsonReply(request.response, 201, {'policy': policy});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'payroll_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505':
          jsonReply(request.response, 409, {'error': 'payroll_duplicate'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {
            'error': 'invalid_payroll_request',
          });
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_payroll_request'});
    }
    return true;
  }

  String _date(Object? value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const FormatException('Invalid payroll period date');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.year < 1 || parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Invalid payroll period date');
    }
    return value;
  }

  bool _isValidDate(Object? value) {
    try {
      _date(value);
      return true;
    } on FormatException {
      return false;
    }
  }

  Uri? _httpsUri(String source, {int maxLength = 1000}) {
    final value = source.trim();
    if (value.isEmpty ||
        value.length > maxLength ||
        value.contains(RegExp(r'[\x00-\x20\x7f]'))) {
      return null;
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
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
      throw const FormatException('Invalid payroll request');
    }
    return body;
  }
}
