/// Pure per-currency reconciliation for payroll payment batches.
///
/// This contract mirrors the existing payment ledger shape but has no database,
/// voucher-writing, or accounting-export side effects. Exact idempotent replay
/// is handled by the caller's operation ledger before invoking this validator.
library;

const _maxInt64 = 9223372036854775807;
const _maxInt32 = 2147483647;
final _maxInt64BigInt = BigInt.from(_maxInt64);

final class PayrollPaymentRecord {
  const PayrollPaymentRecord({
    required this.operationId,
    required this.voucherNo,
    required this.currency,
    required this.amountMinor,
  });

  final String operationId;
  final int voucherNo;
  final String currency;
  final int amountMinor;
}

final class PayrollPaymentProposal {
  const PayrollPaymentProposal({
    required this.currency,
    required this.amountMinor,
  });

  final String currency;
  final int amountMinor;
}

enum PayrollPaymentReconciliationFailure {
  none,
  invalidExpectedTotals,
  invalidOperationId,
  tooManyPayments,
  invalidExistingPayment,
  unexpectedCurrency,
  duplicateExistingOperationCurrency,
  duplicateExistingVoucherCurrency,
  inconsistentExistingVoucher,
  existingPaymentOverflow,
  existingOverpayment,
  duplicateOperation,
  duplicateProposedCurrency,
  invalidProposedAmount,
  paymentExceedsOutstanding,
  voucherNumberOverflow,
  paidAmountOverflow,
}

enum PayrollPaymentSettlementStatus { unpaid, partiallyPaid, paid }

final class PayrollPaymentCurrencyBalance {
  const PayrollPaymentCurrencyBalance({
    required this.expectedMinor,
    required this.paidMinor,
    required this.outstandingMinor,
  });

  final BigInt expectedMinor;
  final BigInt paidMinor;
  final BigInt outstandingMinor;
}

final class PayrollPaymentReconciliationResult {
  const PayrollPaymentReconciliationResult._({
    required this.failure,
    required this.balances,
    required this.status,
    required this.accountingExportEligible,
    this.voucherNo,
  });

  final PayrollPaymentReconciliationFailure failure;
  final Map<String, PayrollPaymentCurrencyBalance> balances;
  final PayrollPaymentSettlementStatus status;

  /// Arithmetic eligibility only; the production export still requires the
  /// payroll run itself to have `status == paid` (migration 060).
  final bool accountingExportEligible;
  final int? voucherNo;

  bool get isValid => failure == PayrollPaymentReconciliationFailure.none;
}

/// Reconciles existing rows with at most one proposed payment per currency.
///
/// Amounts are in the currency's stored minor units. Totals are kept in
/// independent currency buckets; this function never converts or combines
/// currencies. Empty [proposedPayments] computes the current ledger position.
/// A non-empty proposal receives the next voucher number after validation.
PayrollPaymentReconciliationResult reconcilePayrollPayments({
  required Map<String, int> expectedNetMinor,
  required Iterable<PayrollPaymentRecord> existingPayments,
  required String operationId,
  required Iterable<PayrollPaymentProposal> proposedPayments,
}) {
  final expected = <String, BigInt>{};
  if (expectedNetMinor.isEmpty) {
    return _failure(PayrollPaymentReconciliationFailure.invalidExpectedTotals);
  }
  for (final entry in expectedNetMinor.entries) {
    if (!_isCurrency(entry.key) ||
        entry.value <= 0 ||
        BigInt.from(entry.value) > _maxInt64BigInt) {
      return _failure(PayrollPaymentReconciliationFailure.invalidExpectedTotals);
    }
    expected[entry.key] = BigInt.from(entry.value);
  }

  final payments = List<PayrollPaymentRecord>.of(existingPayments);
  final proposals = List<PayrollPaymentProposal>.of(proposedPayments);
  if (proposals.length > 10) {
    return _failure(PayrollPaymentReconciliationFailure.tooManyPayments);
  }

  final paid = {for (final currency in expected.keys) currency: BigInt.zero};
  final operationCurrencies = <(String, String)>{};
  final voucherCurrencies = <(int, String)>{};
  final operationVoucher = <String, int>{};
  final voucherOperation = <int, String>{};
  var maxVoucher = 0;

  for (final payment in payments) {
    if (payment.operationId.trim().isEmpty ||
        payment.voucherNo <= 0 ||
        payment.voucherNo > _maxInt32 ||
        !_isCurrency(payment.currency) ||
        payment.amountMinor <= 0 ||
        BigInt.from(payment.amountMinor) > _maxInt64BigInt) {
      return _failure(PayrollPaymentReconciliationFailure.invalidExistingPayment);
    }
    if (!expected.containsKey(payment.currency)) {
      return _failure(PayrollPaymentReconciliationFailure.unexpectedCurrency);
    }

    final operationCurrency = (payment.operationId, payment.currency);
    if (!operationCurrencies.add(operationCurrency)) {
      return _failure(
        PayrollPaymentReconciliationFailure.duplicateExistingOperationCurrency,
      );
    }
    final voucherCurrency = (payment.voucherNo, payment.currency);
    if (!voucherCurrencies.add(voucherCurrency)) {
      return _failure(
        PayrollPaymentReconciliationFailure.duplicateExistingVoucherCurrency,
      );
    }

    final priorOperationVoucher = operationVoucher[payment.operationId];
    if (priorOperationVoucher != null && priorOperationVoucher != payment.voucherNo) {
      return _failure(
        PayrollPaymentReconciliationFailure.inconsistentExistingVoucher,
      );
    }
    operationVoucher[payment.operationId] = payment.voucherNo;
    final priorVoucherOperation = voucherOperation[payment.voucherNo];
    if (priorVoucherOperation != null && priorVoucherOperation != payment.operationId) {
      return _failure(
        PayrollPaymentReconciliationFailure.inconsistentExistingVoucher,
      );
    }
    voucherOperation[payment.voucherNo] = payment.operationId;
    if (payment.voucherNo > maxVoucher) maxVoucher = payment.voucherNo;

    final nextPaid = paid[payment.currency]! + BigInt.from(payment.amountMinor);
    if (nextPaid > _maxInt64BigInt) {
      return _failure(PayrollPaymentReconciliationFailure.existingPaymentOverflow);
    }
    paid[payment.currency] = nextPaid;
  }

  for (final entry in expected.entries) {
    if (paid[entry.key]! > entry.value) {
      return _failure(PayrollPaymentReconciliationFailure.existingOverpayment);
    }
  }

  if (proposals.isNotEmpty && operationId.trim().isEmpty) {
    return _failure(PayrollPaymentReconciliationFailure.invalidOperationId);
  }
  if (proposals.isNotEmpty && operationVoucher.containsKey(operationId)) {
    // An identical replay is returned by operations.apply upstream; this
    // pure calculator never applies a second copy of an existing operation.
    return _failure(PayrollPaymentReconciliationFailure.duplicateOperation);
  }

  final proposedCurrencies = <String>{};
  for (final proposal in proposals) {
    if (!_isCurrency(proposal.currency) ||
        proposal.amountMinor <= 0 ||
        BigInt.from(proposal.amountMinor) > _maxInt64BigInt) {
      return _failure(PayrollPaymentReconciliationFailure.invalidProposedAmount);
    }
    if (!expected.containsKey(proposal.currency)) {
      return _failure(PayrollPaymentReconciliationFailure.unexpectedCurrency);
    }
    if (!proposedCurrencies.add(proposal.currency)) {
      return _failure(
        PayrollPaymentReconciliationFailure.duplicateProposedCurrency,
      );
    }
    final amount = BigInt.from(proposal.amountMinor);
    final outstanding = expected[proposal.currency]! - paid[proposal.currency]!;
    if (amount > outstanding) {
      return _failure(
        PayrollPaymentReconciliationFailure.paymentExceedsOutstanding,
      );
    }
    final nextPaid = paid[proposal.currency]! + amount;
    if (nextPaid > _maxInt64BigInt) {
      return _failure(PayrollPaymentReconciliationFailure.paidAmountOverflow);
    }
    paid[proposal.currency] = nextPaid;
  }

  int? voucherNo;
  if (proposals.isNotEmpty) {
    if (maxVoucher >= _maxInt32) {
      return _failure(PayrollPaymentReconciliationFailure.voucherNumberOverflow);
    }
    voucherNo = maxVoucher + 1;
  }

  final balances = <String, PayrollPaymentCurrencyBalance>{};
  var anyPaid = false;
  var allPaid = true;
  for (final entry in expected.entries) {
    final currencyPaid = paid[entry.key]!;
    final outstanding = entry.value - currencyPaid;
    balances[entry.key] = PayrollPaymentCurrencyBalance(
      expectedMinor: entry.value,
      paidMinor: currencyPaid,
      outstandingMinor: outstanding,
    );
    anyPaid |= currencyPaid > BigInt.zero;
    allPaid &= outstanding == BigInt.zero;
  }

  final status = allPaid
      ? PayrollPaymentSettlementStatus.paid
      : anyPaid
      ? PayrollPaymentSettlementStatus.partiallyPaid
      : PayrollPaymentSettlementStatus.unpaid;
  return PayrollPaymentReconciliationResult._(
    failure: PayrollPaymentReconciliationFailure.none,
    balances: Map.unmodifiable(balances),
    status: status,
    accountingExportEligible: allPaid,
    voucherNo: voucherNo,
  );
}

PayrollPaymentReconciliationResult _failure(
  PayrollPaymentReconciliationFailure failure,
) => PayrollPaymentReconciliationResult._(
  failure: failure,
  balances: const {},
  status: PayrollPaymentSettlementStatus.unpaid,
  accountingExportEligible: false,
);

bool _isCurrency(String currency) => RegExp(r'^[A-Z]{3}$').hasMatch(currency);
