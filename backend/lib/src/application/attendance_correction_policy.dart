/// Reasons an attendance correction request or decision can be declined.
///
/// This policy is deliberately independent of persistence. Callers must still
/// perform the complete attendance-period checks inside the locked transaction
/// that applies the request or decision.
enum AttendanceCorrectionRejection {
  emptyReason,
  invalidDirection,
  pendingCorrectionExists,
  closedPeriod,
  selfApproval,
  alreadyDecided,
  invalidDecision,
}

/// Immutable attendance values used to show a correction's effective result.
/// A correction is a separate proposal; it never edits the source punch.
final class AttendanceCorrectionPunchValue {
  const AttendanceCorrectionPunchValue({
    required this.occurredAt,
    required this.direction,
  });

  final DateTime occurredAt;
  final String direction;
}

/// Pure validation and projection rules for attendance corrections.
final class AttendanceCorrectionPolicy {
  AttendanceCorrectionPolicy._();

  /// Values accepted by the attendance correction API for a punch direction.
  static const validDirections = {
    'in',
    'out',
    'break_start',
    'break_end',
    'unknown',
  };

  /// Returns a rejection reason, or null when the request is valid.
  ///
  /// [allRelevantPeriodsOpen] must summarize all applicable original,
  /// current/approved, and proposed timestamps for every applicable branch,
  /// computed under the caller's transaction and attendance-company lock.
  static AttendanceCorrectionRejection? validateRequest({
    required String reason,
    required String proposedDirection,
    required bool hasPendingCorrection,
    required bool allRelevantPeriodsOpen,
  }) {
    if (reason.trim().isEmpty) return AttendanceCorrectionRejection.emptyReason;
    if (!validDirections.contains(proposedDirection)) {
      return AttendanceCorrectionRejection.invalidDirection;
    }
    if (hasPendingCorrection) {
      return AttendanceCorrectionRejection.pendingCorrectionExists;
    }
    if (!allRelevantPeriodsOpen) {
      return AttendanceCorrectionRejection.closedPeriod;
    }
    return null;
  }

  /// Returns a rejection reason, or null when the decision is valid.
  ///
  /// Only [approved] and [rejected] are decisions. A requester cannot decide
  /// their own request, and each request accepts at most one decision.
  static AttendanceCorrectionRejection? validateDecision({
    required String requesterId,
    required String actorId,
    required String decision,
    required String reason,
    required bool alreadyDecided,
    required bool allRelevantPeriodsOpen,
  }) {
    if (reason.trim().isEmpty) return AttendanceCorrectionRejection.emptyReason;
    if (decision != 'approved' && decision != 'rejected') {
      return AttendanceCorrectionRejection.invalidDecision;
    }
    if (requesterId == actorId) {
      return AttendanceCorrectionRejection.selfApproval;
    }
    if (alreadyDecided) return AttendanceCorrectionRejection.alreadyDecided;
    if (!allRelevantPeriodsOpen) {
      return AttendanceCorrectionRejection.closedPeriod;
    }
    return null;
  }

  /// Projects the value to display without modifying the original punch.
  ///
  /// Pending and rejected corrections leave the original value effective;
  /// only an approved correction supplies the effective value from its
  /// proposal. The persisted punch remains unchanged in every case.
  static AttendanceCorrectionPunchValue effectiveValue({
    required AttendanceCorrectionPunchValue original,
    required AttendanceCorrectionPunchValue proposed,
    required String status,
  }) {
    if (!{'pending', 'approved', 'rejected'}.contains(status)) {
      throw ArgumentError.value(status, 'status', 'Invalid correction status');
    }
    return status == 'approved' ? proposed : original;
  }
}
