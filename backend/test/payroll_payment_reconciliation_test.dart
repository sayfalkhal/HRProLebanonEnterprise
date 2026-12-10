import 'package:hrpro_backend/src/application/payroll_payment_reconciliation.dart';
import 'package:test/test.dart';

void main() {
  group('payroll payment reconciliation', () {
    test('keeps USD and LBP partial balances independent', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000, 'LBP': 200000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 400,
          ),
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'LBP',
            amountMinor: 100000,
          ),
        ],
        operationId: 'operation-2',
        proposedPayments: const [
          PayrollPaymentProposal(currency: 'USD', amountMinor: 600),
          PayrollPaymentProposal(currency: 'LBP', amountMinor: 50000),
        ],
      );

      expect(result.failure, PayrollPaymentReconciliationFailure.none);
      expect(result.status, PayrollPaymentSettlementStatus.partiallyPaid);
      expect(result.accountingExportEligible, isFalse);
      expect(result.voucherNo, 2);
      expect(result.balances.keys, containsAll(['USD', 'LBP']));
      expect(result.balances.keys, hasLength(2));
      expect(result.balances['USD']!.expectedMinor, BigInt.from(1000));
      expect(result.balances['USD']!.paidMinor, BigInt.from(1000));
      expect(result.balances['USD']!.outstandingMinor, BigInt.zero);
      expect(result.balances['LBP']!.expectedMinor, BigInt.from(200000));
      expect(result.balances['LBP']!.paidMinor, BigInt.from(150000));
      expect(result.balances['LBP']!.outstandingMinor, BigInt.from(50000));
    });

    test('accepts exact remaining balance and marks fully paid for export', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000, 'LBP': 200000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 400,
          ),
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'LBP',
            amountMinor: 100000,
          ),
        ],
        operationId: 'operation-2',
        proposedPayments: const [
          PayrollPaymentProposal(currency: 'USD', amountMinor: 600),
          PayrollPaymentProposal(currency: 'LBP', amountMinor: 100000),
        ],
      );

      expect(result.isValid, isTrue);
      expect(result.status, PayrollPaymentSettlementStatus.paid);
      expect(result.accountingExportEligible, isTrue);
      expect(result.voucherNo, 2);
      expect(result.balances['USD']!.outstandingMinor, BigInt.zero);
      expect(result.balances['LBP']!.outstandingMinor, BigInt.zero);
    });

    test('read-only reconciliation reports unpaid balances without a voucher', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000, 'LBP': 200000},
        existingPayments: const [],
        operationId: '',
        proposedPayments: const [],
      );

      expect(result.failure, PayrollPaymentReconciliationFailure.none);
      expect(result.status, PayrollPaymentSettlementStatus.unpaid);
      expect(result.accountingExportEligible, isFalse);
      expect(result.voucherNo, isNull);
      expect(result.balances['USD']!.outstandingMinor, BigInt.from(1000));
      expect(result.balances['LBP']!.outstandingMinor, BigInt.from(200000));
    });

    test('does not accept a payment larger than its currency outstanding', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 700,
          ),
        ],
        operationId: 'operation-2',
        proposedPayments: const [
          PayrollPaymentProposal(currency: 'USD', amountMinor: 301),
        ],
      );

      expect(
        result.failure,
        PayrollPaymentReconciliationFailure.paymentExceedsOutstanding,
      );
      expect(result.accountingExportEligible, isFalse);
    });

    test('rejects duplicate operation and currency in existing records', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 200,
          ),
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 2,
            currency: 'USD',
            amountMinor: 300,
          ),
        ],
        operationId: '',
        proposedPayments: const [],
      );

      expect(
        result.failure,
        PayrollPaymentReconciliationFailure.duplicateExistingOperationCurrency,
      );
    });

    test('rejects duplicate voucher and currency but permits cross-currency voucher', () {
      final duplicateVoucher = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 200,
          ),
          PayrollPaymentRecord(
            operationId: 'operation-2',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 300,
          ),
        ],
        operationId: '',
        proposedPayments: const [],
      );
      expect(
        duplicateVoucher.failure,
        PayrollPaymentReconciliationFailure.duplicateExistingVoucherCurrency,
      );

      final sharedVoucher = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000, 'LBP': 200000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 200,
          ),
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'LBP',
            amountMinor: 30000,
          ),
        ],
        operationId: '',
        proposedPayments: const [],
      );
      expect(sharedVoucher.isValid, isTrue);
      expect(sharedVoucher.balances['USD']!.paidMinor, BigInt.from(200));
      expect(sharedVoucher.balances['LBP']!.paidMinor, BigInt.from(30000));
    });

    test('rejects a repeated currency within one proposed voucher batch', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000},
        existingPayments: const [],
        operationId: 'operation-1',
        proposedPayments: const [
          PayrollPaymentProposal(currency: 'USD', amountMinor: 200),
          PayrollPaymentProposal(currency: 'USD', amountMinor: 300),
        ],
      );

      expect(
        result.failure,
        PayrollPaymentReconciliationFailure.duplicateProposedCurrency,
      );
    });

    test('accepts ten proposed currencies and rejects an eleventh', () {
      final currencies = List.generate(
        11,
        (index) => String.fromCharCodes([65, 65, 65 + index]),
      );
      final expected = {for (final currency in currencies) currency: 10};

      final tenPayments = reconcilePayrollPayments(
        expectedNetMinor: expected,
        existingPayments: const [],
        operationId: 'operation-1',
        proposedPayments: [
          for (final currency in currencies.take(10))
            PayrollPaymentProposal(currency: currency, amountMinor: 1),
        ],
      );
      expect(tenPayments.isValid, isTrue);
      expect(tenPayments.voucherNo, 1);

      final elevenPayments = reconcilePayrollPayments(
        expectedNetMinor: expected,
        existingPayments: const [],
        operationId: 'operation-2',
        proposedPayments: [
          for (final currency in currencies)
            PayrollPaymentProposal(currency: currency, amountMinor: 1),
        ],
      );
      expect(
        elevenPayments.failure,
        PayrollPaymentReconciliationFailure.tooManyPayments,
      );
    });

    test('rejects proposals with a blank operation ID', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000},
        existingPayments: const [],
        operationId: '  ',
        proposedPayments: const [
          PayrollPaymentProposal(currency: 'USD', amountMinor: 1),
        ],
      );

      expect(result.failure, PayrollPaymentReconciliationFailure.invalidOperationId);
    });

    test('rejects inconsistent operation and voucher history', () {
      final inconsistentOperation = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000, 'LBP': 100000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 100,
          ),
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 2,
            currency: 'LBP',
            amountMinor: 1000,
          ),
        ],
        operationId: '',
        proposedPayments: const [],
      );
      expect(
        inconsistentOperation.failure,
        PayrollPaymentReconciliationFailure.inconsistentExistingVoucher,
      );

      final inconsistentVoucher = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000, 'LBP': 100000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 100,
          ),
          PayrollPaymentRecord(
            operationId: 'operation-2',
            voucherNo: 1,
            currency: 'LBP',
            amountMinor: 1000,
          ),
        ],
        operationId: '',
        proposedPayments: const [],
      );
      expect(
        inconsistentVoucher.failure,
        PayrollPaymentReconciliationFailure.inconsistentExistingVoucher,
      );
    });

    test('rejects an already-overpaid existing ledger', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 1001,
          ),
        ],
        operationId: '',
        proposedPayments: const [],
      );

      expect(result.failure, PayrollPaymentReconciliationFailure.existingOverpayment);
    });

    test('rejects an operation already present rather than applying it twice', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: 200,
          ),
        ],
        operationId: 'operation-1',
        proposedPayments: const [
          PayrollPaymentProposal(currency: 'USD', amountMinor: 200),
        ],
      );

      expect(result.failure, PayrollPaymentReconciliationFailure.duplicateOperation);
    });

    test('rejects currencies absent from payroll expected totals', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000, 'LBP': 200000},
        existingPayments: const [],
        operationId: 'operation-1',
        proposedPayments: const [
          PayrollPaymentProposal(currency: 'EUR', amountMinor: 100),
        ],
      );

      expect(result.failure, PayrollPaymentReconciliationFailure.unexpectedCurrency);
    });

    test('rejects non-positive proposals and invalid expected totals', () {
      final invalidProposal = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000},
        existingPayments: const [],
        operationId: 'operation-1',
        proposedPayments: const [
          PayrollPaymentProposal(currency: 'USD', amountMinor: 0),
        ],
      );
      expect(
        invalidProposal.failure,
        PayrollPaymentReconciliationFailure.invalidProposedAmount,
      );

      final invalidExpected = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 0},
        existingPayments: const [],
        operationId: '',
        proposedPayments: const [],
      );
      expect(
        invalidExpected.failure,
        PayrollPaymentReconciliationFailure.invalidExpectedTotals,
      );
    });

    test('rejects accumulated payment totals over signed int64', () {
      const largeInstallment = 4700000000000000000;
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 9223372036854775807},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 1,
            currency: 'USD',
            amountMinor: largeInstallment,
          ),
          PayrollPaymentRecord(
            operationId: 'operation-2',
            voucherNo: 2,
            currency: 'USD',
            amountMinor: largeInstallment,
          ),
        ],
        operationId: '',
        proposedPayments: const [],
      );

      expect(
        result.failure,
        PayrollPaymentReconciliationFailure.existingPaymentOverflow,
      );
    });

    test('rejects a newly proposed payment at voucher number overflow', () {
      final result = reconcilePayrollPayments(
        expectedNetMinor: const {'USD': 1000},
        existingPayments: const [
          PayrollPaymentRecord(
            operationId: 'operation-1',
            voucherNo: 2147483647,
            currency: 'USD',
            amountMinor: 200,
          ),
        ],
        operationId: 'operation-2',
        proposedPayments: const [
          PayrollPaymentProposal(currency: 'USD', amountMinor: 200),
        ],
      );

      expect(
        result.failure,
        PayrollPaymentReconciliationFailure.voucherNumberOverflow,
      );
    });
  });
}
