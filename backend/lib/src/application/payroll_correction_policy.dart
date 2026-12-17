/// Rejections returned by the isolated payroll correction policy.
enum PayrollCorrectionRejection {
  emptyReason,
  reasonTooLong,
  originalRunNotLocked,
  activeCorrectionExists,
  invalidDecision,
  correctionNotPending,
  selfApproval,
  missingOriginalRunLink,
  approvalRequired,
  duplicateSettlement,
  settlementReplayMissing,
  invalidCurrency,
  amountOverflow,
}

/// Pure policy for requesting corrections to locked payroll runs.
///
/// Persistence callers must recheck these facts while holding the original
/// run's transaction lock. An approved correction is represented by a new run
/// linked to the original; this policy never edits the original run or its
/// payroll lines.
final class PayrollCorrectionPolicy {
  PayrollCorrectionPolicy._();

  static const int maxReasonLength = 2000;
  static const Set<String> _decisions = {'approved', 'rejected'};

  /// Returns a rejection or null when a correction request can be created.
  ///
  /// [hasActiveCorrection] covers requests in pending or approved state. A
  /// resolved rejection does not prevent a later, separately authorized
  /// request, subject to a new idempotency operation at the persistence layer.
  static PayrollCorrectionRejection? validateRequest({
    required String originalRunStatus,
    required String reason,
    required bool hasActiveCorrection,
  }) {
    if (reason.trim().isEmpty) return PayrollCorrectionRejection.emptyReason;
    if (reason.trim().length > maxReasonLength) {
      return PayrollCorrectionRejection.reasonTooLong;
    }
    if (originalRunStatus != 'locked') {
      return PayrollCorrectionRejection.originalRunNotLocked;
    }
    if (hasActiveCorrection) {
      return PayrollCorrectionRejection.activeCorrectionExists;
    }
    return null;
  }

  /// Returns a rejection or null when a pending correction may be decided.
  ///
  /// The decision must be made by someone other than the requester, while
  /// the original run remains locked and the correction remains linked to it.
  static PayrollCorrectionRejection? validateDecision({
    required String requesterId,
    required String actorId,
    required String decision,
    required String correctionStatus,
    required String originalRunStatus,
    required bool hasOriginalRunLink,
  }) {
    if (!_decisions.contains(decision)) {
      return PayrollCorrectionRejection.invalidDecision;
    }
    if (correctionStatus != 'pending') {
      return PayrollCorrectionRejection.correctionNotPending;
    }
    if (requesterId == actorId) return PayrollCorrectionRejection.selfApproval;
    if (originalRunStatus != 'locked') {
      return PayrollCorrectionRejection.originalRunNotLocked;
    }
    if (!hasOriginalRunLink) {
      return PayrollCorrectionRejection.missingOriginalRunLink;
    }
    return null;
  }

  /// Payments against the original are held until corrections are resolved.
  ///
  /// The database transaction must evaluate this against pending and approved
  /// corrections before recording payment. Corrective runs settle separately.
  static bool canRecordPayment({
    required String runStatus,
    required bool hasActiveCorrection,
  }) => runStatus == 'locked' && !hasActiveCorrection;

  /// Ensures an approved correction is represented by a distinct linked run.
  ///
  /// This is a link check only; authorization ownership, idempotency and
  /// uniqueness must also be enforced by the persistence transaction.
  static PayrollCorrectionRejection? validateCorrectiveRun({
    required String originalRunId,
    required String? correctiveRunCorrectsRunId,
    required bool approvalRecorded,
  }) {
    if (!approvalRecorded) return PayrollCorrectionRejection.approvalRequired;
    if (originalRunId.trim().isEmpty ||
        correctiveRunCorrectsRunId != originalRunId) {
      return PayrollCorrectionRejection.missingOriginalRunLink;
    }
    return null;
  }

  /// Rejects a second settlement while allowing an idempotent replay to
  /// return the result already stored for that same operation key.
  static PayrollCorrectionRejection? validateSettlement({
    required bool approvalRecorded,
    required bool settlementAlreadyExists,
    required bool idempotentReplay,
  }) {
    if (!approvalRecorded) return PayrollCorrectionRejection.approvalRequired;
    if (idempotentReplay && !settlementAlreadyExists) {
      return PayrollCorrectionRejection.settlementReplayMissing;
    }
    if (settlementAlreadyExists && !idempotentReplay) {
      return PayrollCorrectionRejection.duplicateSettlement;
    }
    return null;
  }
}

/// A correction amount in a single currency's integer minor units.
final class PayrollCorrectionAmount {
  const PayrollCorrectionAmount({
    required this.currency,
    required this.amountMinor,
  });

  final String currency;
  final int amountMinor;
}

/// Currency-safe aggregation for correction deltas.
///
/// No FX conversion or netting across currencies is performed. Invalid currency
/// codes and integer overflow return null so callers can reject the entire
/// correction rather than persist a partial total.
final class PayrollCorrectionAmounts {
  PayrollCorrectionAmounts._();

  static Map<String, int>? aggregateByCurrency(
    Iterable<PayrollCorrectionAmount> amounts,
  ) {
    final totals = <String, BigInt>{};
    var hasAmount = false;
    for (final amount in amounts) {
      hasAmount = true;
      final currency = amount.currency;
      if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) return null;
      totals[currency] =
          (totals[currency] ?? BigInt.zero) + BigInt.from(amount.amountMinor);
    }
    if (!hasAmount) return null;
    const max = 0x7fffffffffffffff;
    for (final total in totals.values) {
      if (total > BigInt.from(max) || total < BigInt.from(-max - 1)) {
        return null;
      }
    }
    return {
      for (final entry in totals.entries) entry.key: entry.value.toInt(),
    };
  }
}
