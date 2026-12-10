/// A validated compensatory-leave credit request prepared for a future ledger
/// integration.
///
/// This value is only an integration intent. Creating it does not reserve,
/// post, or otherwise mutate a leave balance. The T052 ledger integration must
/// enforce uniqueness for [idempotencyKey] in the same transaction that posts
/// the credit. Until that dependency is complete, callers must not write this
/// intent to a ledger.
final class CompensatoryLeaveCreditIntent {
  const CompensatoryLeaveCreditIntent._({
    required this.overtimeDecisionId,
    required this.companyId,
    required this.employeeId,
    required this.approvedMinutes,
    required this.entitlementMinutes,
    required this.idempotencyKey,
  });

  /// The immutable approved overtime decision that created this entitlement.
  final String overtimeDecisionId;

  /// Tenant/company scope verified by the caller when loading the decision.
  final String companyId;

  /// Employee scope verified by the caller when loading the overtime request.
  final String employeeId;

  /// Exact whole minutes approved by the overtime decision.
  final int approvedMinutes;

  /// Exact whole minutes to credit to compensatory leave.
  final int entitlementMinutes;

  /// Stable identity for retries of this decision's credit.
  ///
  /// A ledger adapter must use this as a unique idempotency key. The identity
  /// is scoped to company and persisted overtime decision, so inconsistent
  /// employee IDs cannot bypass duplicate detection. The ledger must reject
  /// reuse of this key with a different payload, including another employee
  /// ID or amount.
  final String idempotencyKey;

  /// This contract prepares a pending intent only.
  String get state => 'pending';
}

/// Validates the boundary between an approved overtime decision and a future
/// compensatory-leave balance credit.
///
/// This class deliberately has no dependency on the leave ledger. T052 must
/// define the ledger transaction and unique-key enforcement before an adapter
/// can post the returned intent.
final class CompensatoryLeaveCreditContract {
  const CompensatoryLeaveCreditContract();

  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Prepares one idempotent intent from a persisted overtime decision.
  ///
  /// [decision] must be approved, [settlementMethod] must be the documented
  /// compensatory_leave choice, and the entitlement must equal the approved
  /// whole-minute amount exactly. Callers must first load the decision and its
  /// request through the authorized company/employee scope; this pure
  /// contract validates identifiers and values but does not query storage.
  CompensatoryLeaveCreditIntent prepare({
    required String overtimeDecisionId,
    required String companyId,
    required String employeeId,
    required String decision,
    required String settlementMethod,
    required int? approvedMinutes,
    required int? compensatoryLeaveMinutes,
  }) {
    final normalizedDecisionId = _normalizeUuid(
      overtimeDecisionId,
      'overtimeDecisionId',
    );
    final normalizedCompanyId = _normalizeUuid(companyId, 'companyId');
    final normalizedEmployeeId = _normalizeUuid(employeeId, 'employeeId');

    if (decision != 'approved') {
      throw const FormatException(
        'Only an approved overtime decision can create a leave credit.',
      );
    }
    if (settlementMethod != 'compensatory_leave') {
      throw const FormatException(
        'A compensatory leave credit requires compensatory_leave settlement.',
      );
    }
    if (approvedMinutes == null || approvedMinutes <= 0) {
      throw const FormatException(
        'Approved overtime minutes must be a positive whole number.',
      );
    }
    if (compensatoryLeaveMinutes == null ||
        compensatoryLeaveMinutes <= 0 ||
        compensatoryLeaveMinutes != approvedMinutes) {
      throw const FormatException(
        'Compensatory leave minutes must equal approved overtime minutes.',
      );
    }

    return CompensatoryLeaveCreditIntent._(
      overtimeDecisionId: normalizedDecisionId,
      companyId: normalizedCompanyId,
      employeeId: normalizedEmployeeId,
      approvedMinutes: approvedMinutes,
      entitlementMinutes: compensatoryLeaveMinutes,
      idempotencyKey:
          'compensatory-leave:v1:'
          '$normalizedCompanyId:$normalizedDecisionId',
    );
  }

  String _normalizeUuid(String value, String name) {
    if (!_uuid.hasMatch(value)) {
      throw FormatException('$name must be a UUID.');
    }
    return value.toLowerCase();
  }
}
