import 'dart:io';

import 'package:test/test.dart';

void main() {
  final source = File('lib/presentation/employee_loans.dart').readAsStringSync();

  group('T076 loan collection UI source contracts (NOT RUN)', () {
    test('record, approval and reversal controls use separate access flags', () {
      expect(source, contains('canRecordPayrollCollection'));
      expect(source, contains('canApprovePayrollCollection'));
      expect(source, contains('canRecordPayrollCollection &&'));
      expect(source, contains('if (canApprovePayrollCollection)'));
      expect(source, contains('onApproveCollection'));
      expect(source, contains('onReverseCollection'));
    });

    test('evidence form links exact installment and requests an explicit reference', () {
      expect(source, contains("widget.installment['id'] as String"));
      expect(source, contains("widget.loan['currency'] as String"));
      expect(source, contains("widget.installment['amount'] as String"));
      expect(source, contains('Payroll run ID'));
      expect(source, contains('Frozen payroll line number'));
      expect(source, contains('Payroll payment ID'));
      expect(source, contains('Collection evidence reference'));
      expect(source, contains('recordPayrollLoanCollectionEvidence('));
    });

    test('approval and reversal call distinct APIs and require reversal reason', () {
      expect(source, contains('approvePayrollLoanCollectionEvidence('));
      expect(source, contains('reversePayrollLoanCollection('));
      expect(source, contains("if (!widget.approve && reason.isEmpty)"));
      expect(source, contains('Audited reversal reason'));
      expect(source, contains('newOperationId()'));
    });
  });
}
