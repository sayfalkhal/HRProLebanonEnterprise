/// The mutually exclusive way an approved overtime request is settled.
///
/// A request has exactly one choice. Selecting [compensatoryLeave] never also
/// grants a financial settlement; selecting [financial] grants no leave
/// minutes.
enum OvertimeSettlementChoice {
  financial,
  compensatoryLeave;

  /// The value used by the API's `settlement_method` field.
  String get apiValue {
    switch (this) {
      case OvertimeSettlementChoice.financial:
        return 'cash';
      case OvertimeSettlementChoice.compensatoryLeave:
        return 'compensatory_leave';
    }
  }
}

/// An immutable settlement decision for one overtime request.
///
/// [requestId] identifies the request whose approved overtime is being
/// settled. Consumers should persist this decision as that request's single
/// settlement choice so the same request cannot be settled twice.
class CompensatoryLeaveSettlement {
  const CompensatoryLeaveSettlement._({
    required this.requestId,
    required this.choice,
    required this.approvedOvertimeMinutes,
    required this.compensatoryLeaveMinutes,
  });

  final String requestId;
  final OvertimeSettlementChoice choice;
  final int approvedOvertimeMinutes;

  /// The leave entitlement in minutes, or `null` for financial settlement.
  ///
  /// When present, this is exactly the approved overtime duration. It does
  /// not apply an overtime pay factor, conversion ratio, or legal rate.
  final int? compensatoryLeaveMinutes;

  bool get isCompensatoryLeave =>
      choice == OvertimeSettlementChoice.compensatoryLeave;
}

/// Pure policy for choosing a single settlement for approved overtime.
class CompensatoryLeavePolicy {
  const CompensatoryLeavePolicy();

  /// Creates one immutable settlement decision for an overtime request.
  ///
  /// The request must be approved and have a positive whole-minute
  /// entitlement. Invalid request IDs or durations, and unapproved requests,
  /// are rejected with a clear [ArgumentError].
  CompensatoryLeaveSettlement settle({
    required String requestId,
    required bool isApproved,
    required int? approvedOvertimeMinutes,
    required OvertimeSettlementChoice choice,
  }) {
    if (requestId.trim().isEmpty) {
      throw ArgumentError.value(requestId, 'requestId', 'Must not be empty');
    }
    if (!isApproved) {
      throw ArgumentError.value(
        isApproved,
        'isApproved',
        'Overtime must be approved before it can be settled',
      );
    }
    if (approvedOvertimeMinutes == null || approvedOvertimeMinutes <= 0) {
      throw ArgumentError.value(
        approvedOvertimeMinutes,
        'approvedOvertimeMinutes',
        'Must be a positive approved overtime duration in minutes',
      );
    }

    return CompensatoryLeaveSettlement._(
      requestId: requestId,
      choice: choice,
      approvedOvertimeMinutes: approvedOvertimeMinutes,
      compensatoryLeaveMinutes:
          choice == OvertimeSettlementChoice.compensatoryLeave
          ? approvedOvertimeMinutes
          : null,
    );
  }
}

