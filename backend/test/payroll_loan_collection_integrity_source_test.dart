import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final from = source.indexOf(start);
  if (from < 0) throw StateError('Missing source marker: $start');
  final to = source.indexOf(end, from + start.length);
  if (to < 0) throw StateError('Missing source marker: $end');
  return source.substring(from, to);
}

void main() {
  final loans = File('lib/src/data/employee_loans.dart').readAsStringSync();
  final payroll = File('lib/src/data/payroll_runs.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_loan_request.dart')
      .readAsStringSync();

  group('T076 payroll loan collection source contracts (NOT RUN)', () {
    test('each installment receives a durable identity and an individual line', () {
      expect(loans, contains('INSERT INTO hr.employee_loan_installment'));
      final scheduled = _section(
        payroll,
        'Future<({int lines, int issues})> _addScheduledDebtDeductions({',
        'Future<',
      );
      expect(scheduled, contains('FOR UPDATE'));
      expect(scheduled, contains('installment_no=@number'));
      expect(scheduled, contains('loanInstallmentId: installment.id'));
      expect(scheduled, contains('branchId: branchId'));
      expect(scheduled, contains('for (final installment in dueInstallments)'));
      expect(payroll, contains('loan_installment_id,branch_id'));
      expect(payroll, contains("'branch_id': employeeRow[4]"));
      final manualPayment = _section(
        loans,
        'Future<Map<String, dynamic>> recordPayment({',
        'Future<Map<String, dynamic>> recordPayrollCollectionEvidence({',
      );
      expect(manualPayment, contains('if (remainingPayment < due)'));
      expect(manualPayment, contains("installment['remaining_minor'] = '0'"));
    });

    test('evidence matches the frozen deduction and run payment independently', () {
      final evidence = _section(
        loans,
        'Future<Map<String, dynamic>> recordPayrollCollectionEvidence({',
        'Future<Map<String, dynamic>> approvePayrollCollectionEvidence({',
      );
      expect(evidence, contains('sha256.convert(utf8.encode(reference))'));
      expect(evidence, contains('JOIN hr.payroll_run_payment p'));
      expect(evidence, contains("AND r.status='paid'"));
      expect(evidence, contains('l.loan_installment_id=CAST(@installment AS uuid)'));
      expect(evidence, contains('l.amount_minor=@amount'));
      expect(evidence, contains('p.currency=@currency'));
      expect(evidence, contains('INSERT INTO hr.payroll_loan_collection_evidence'));
      expect(evidence, contains('operations.apply('));
      expect(evidence, contains('_requirePayrollCollectionBranchAccess('));
    });

    test('a paid run without a concrete evidence record cannot settle the loan', () {
      final approval = _section(
        loans,
        'Future<Map<String, dynamic>> approvePayrollCollectionEvidence({',
        'Future<Map<String, dynamic>> reversePayrollCollection({',
      );
      expect(approval, contains('FROM hr.payroll_loan_collection_evidence'));
      expect(approval, contains('JOIN hr.payroll_run_payment p'));
      expect(approval, contains("r.status='paid'"));
      expect(approval, contains('INSERT INTO hr.payroll_loan_collection_settlement'));
      expect(approval, contains('UPDATE hr.employee_loan SET payload_ciphertext=@payload'));
    });

    test('independent approval locks and revalidates before changing balances', () {
      final approval = _section(
        loans,
        'Future<Map<String, dynamic>> approvePayrollCollectionEvidence({',
        'Future<Map<String, dynamic>> reversePayrollCollection({',
      );
      expect(approval, contains("permission: 'employee.manage'"));
      expect(approval, contains("requiredPermission: 'payroll.loan_collection_approve'"));
      expect(approval, contains('rows.single[9] == actor'));
      expect(approval, contains('run_id=CAST(@run AS uuid)'));
      expect(approval, contains('FOR UPDATE'));
      expect(approval, contains('_requirePayrollCollectionBranchAccess('));
      expect(approval, contains('l.source_id=CAST(@loan AS uuid)'));
      expect(approval, contains('l.loan_installment_id=CAST(@installment AS uuid)'));
      expect(approval, contains('p.currency=@currency'));
      expect(approval, contains('target[\'remaining_minor\']'));
      expect(approval, contains('!= amountMinor'));
      expect(approval, contains('INSERT INTO hr.payroll_loan_collection_approval'));
      expect(approval, contains('INSERT INTO hr.payroll_loan_collection_settlement'));
      expect(approval, contains('UPDATE hr.employee_loan SET payload_ciphertext=@payload'));
      expect(approval, contains('_history('));
      expect(approval, contains('_audit('));
    });

    test('reversal is separately approved, append-only and rejects later payments', () {
      final reversal = _section(
        loans,
        'Future<Map<String, dynamic>> reversePayrollCollection({',
        'Future<List<Map<String, dynamic>>> history({',
      );
      expect(reversal, contains("permission: 'employee.manage'"));
      expect(reversal, contains("requiredPermission: 'payroll.loan_collection_approve'"));
      expect(reversal, contains('_requirePayrollCollectionBranchAccess('));
      expect(reversal, contains('e.run_id=CAST(@run AS uuid)'));
      expect(reversal, contains('payments.last[\'evidence_id\'] != evidence'));
      expect(reversal, contains('INSERT INTO hr.payroll_loan_collection_reversal'));
      expect(reversal, contains('DELETE FROM hr.payroll_loan_collection_settlement'));
      expect(reversal, contains("details['reversals'] = ["));
      expect(reversal, contains("action: 'employee.loan_payroll_collection_reversed'"));
      final validator = _section(loans, 'void _validateLedger(', 'bool _isDate(');
      expect(validator, contains('reversedEvidence'));
      expect(validator, contains('matchedReversals.length != reversedEvidence.length'));
      expect(request, contains("action == 'approve'"));
      expect(request, contains("action == 'reverse'"));
    });

    test('idempotency, row locks, rollback and tenant scope cover concurrent retries', () {
      expect(loans, contains("canonicalInput: jsonEncode(["));
      expect(loans, contains('operations.apply('));
      expect(loans, contains('FOR UPDATE'));
      expect(loans, contains("requiredPermission: 'payroll.loan_collection_approve'"));
      expect(request, contains('operationId(request)'));
      expect(request, contains('run: run'));
    });
  });
}
