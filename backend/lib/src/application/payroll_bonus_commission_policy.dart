import 'dart:convert';

/// Policy checks for bonus and commission entries supplied to payroll.
///
/// This module is intentionally independent of persistence and payroll
/// calculation. Callers must provide permissions and approval data from
/// trusted server-side records; this class does not grant or infer them.
enum PayrollBonusCommissionKind { bonus, commission }

enum PayrollBonusCommissionApprovalStatus { pending, approved, rejected }

enum PayrollBonusCommissionPolicyFailure {
  missingManagePermission,
  missingSensitiveReadPermission,
  runNotEditable,
  emptyBatch,
  tooManyEntries,
  invalidScope,
  mixedScope,
  invalidSourceReference,
  invalidCurrency,
  invalidAmount,
  duplicateSourceReference,
}

/// One proposed bonus or commission, expressed in its own currency.
///
/// [sourceReference] must identify the originating business event consistently
/// across retries. [approvalReference] is opaque evidence supplied by the
/// integrated approval workflow; no approval role or financial rule is
/// inferred here.
final class PayrollBonusCommissionEntry {
  const PayrollBonusCommissionEntry({
    required this.kind,
    required this.companyId,
    required this.runId,
    required this.employeeId,
    required this.sourceReference,
    required this.currency,
    required this.amountMinor,
    required this.approvalStatus,
    this.approvalReference,
  });

  final PayrollBonusCommissionKind kind;
  final String companyId;
  final String runId;
  final String employeeId;
  final String sourceReference;
  final String currency;
  final BigInt amountMinor;
  final PayrollBonusCommissionApprovalStatus approvalStatus;
  final String? approvalReference;
}

/// Validates payroll entry identity, existing authorization, and approval
/// gates without calculating or converting amounts.
final class PayrollBonusCommissionPolicy {
  PayrollBonusCommissionPolicy._();

  static final BigInt maxAmountMinor = BigInt.parse('9223372036854775807');

  /// Makes a stable duplicate key for one source event within a payroll run.
  /// Currency is deliberately omitted: changing a currency must not make a
  /// replay of the same source event look like a new bonus or commission.
  static String? identityKey(PayrollBonusCommissionEntry entry) {
    final sourceReference = entry.sourceReference.trim();
    if (sourceReference.isEmpty ||
        sourceReference.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      return null;
    }
    return jsonEncode([
      entry.kind.name,
      entry.companyId.trim().toLowerCase(),
      entry.runId.trim().toLowerCase(),
      entry.employeeId.trim().toLowerCase(),
      sourceReference,
    ]);
  }

  /// Checks a candidate batch before import.
  ///
  /// The required permissions mirror the existing payroll import checks:
  /// `employee.manage` and `employee.read_sensitive`. Authorization must be
  /// resolved by the caller, not supplied from client input. Pending entries
  /// may be recorded for approval, but [canUseInPayroll] and [canDisburse]
  /// reject them until approval evidence is present.
  static Set<PayrollBonusCommissionPolicyFailure> validateImport({
    required List<PayrollBonusCommissionEntry> entries,
    required Set<String> existingIdentityKeys,
    required String runStatus,
    required bool canManageEmployee,
    required bool canReadSensitive,
  }) {
    final failures = <PayrollBonusCommissionPolicyFailure>{};
    if (!canManageEmployee) {
      failures.add(
        PayrollBonusCommissionPolicyFailure.missingManagePermission,
      );
    }
    if (!canReadSensitive) {
      failures.add(
        PayrollBonusCommissionPolicyFailure.missingSensitiveReadPermission,
      );
    }
    if (runStatus != 'attendance_import') {
      failures.add(PayrollBonusCommissionPolicyFailure.runNotEditable);
    }
    if (entries.isEmpty) {
      failures.add(PayrollBonusCommissionPolicyFailure.emptyBatch);
    } else if (entries.length > 500) {
      failures.add(PayrollBonusCommissionPolicyFailure.tooManyEntries);
    }

    if (entries.any(
      (entry) =>
          entry.companyId.trim().isEmpty ||
          entry.runId.trim().isEmpty ||
          entry.employeeId.trim().isEmpty,
    )) {
      failures.add(PayrollBonusCommissionPolicyFailure.invalidScope);
    }
    if (entries.isNotEmpty &&
        entries.any(
          (entry) =>
              entry.companyId.trim().toLowerCase() !=
                  entries.first.companyId.trim().toLowerCase() ||
              entry.runId.trim().toLowerCase() !=
                  entries.first.runId.trim().toLowerCase(),
        )) {
      failures.add(PayrollBonusCommissionPolicyFailure.mixedScope);
    }

    final seen = <String>{...existingIdentityKeys};
    for (final entry in entries) {
      if (!_validSourceReference(entry.sourceReference)) {
        failures.add(
          PayrollBonusCommissionPolicyFailure.invalidSourceReference,
        );
      }
      if (!RegExp(r'^[A-Z]{3}$').hasMatch(entry.currency)) {
        failures.add(PayrollBonusCommissionPolicyFailure.invalidCurrency);
      }
      if (entry.amountMinor <= BigInt.zero ||
          entry.amountMinor > maxAmountMinor) {
        failures.add(PayrollBonusCommissionPolicyFailure.invalidAmount);
      }

      final key = identityKey(entry);
      if (key != null && !seen.add(key)) {
        failures.add(
          PayrollBonusCommissionPolicyFailure.duplicateSourceReference,
        );
      }
    }
    return Set.unmodifiable(failures);
  }

  /// Whether an entry may be included in a calculated payroll run.
  static bool canUseInPayroll(PayrollBonusCommissionEntry entry) =>
      _validEntry(entry) &&
      entry.approvalStatus ==
          PayrollBonusCommissionApprovalStatus.approved &&
      _validSourceReference(entry.approvalReference ?? '');

  /// Whether a payroll entry may be paid under the existing locked-run gate.
  ///
  /// The policy requires an approved entry and both existing payroll
  /// permissions. It does not create approval decisions or payment records.
  static bool canDisburse({
    required PayrollBonusCommissionEntry entry,
    required String runStatus,
    required bool canManageEmployee,
    required bool canReadSensitive,
  }) =>
      runStatus == 'locked' &&
      canManageEmployee &&
      canReadSensitive &&
      canUseInPayroll(entry);

  /// Groups entries by their original currency without summing or converting.
  /// Call [validateImport] before using groups for a payroll operation.
  static Map<String, List<PayrollBonusCommissionEntry>> groupByCurrency(
    Iterable<PayrollBonusCommissionEntry> entries,
  ) {
    final groups = <String, List<PayrollBonusCommissionEntry>>{};
    for (final entry in entries) {
      (groups[entry.currency] ??= []).add(entry);
    }
    return Map.unmodifiable({
      for (final group in groups.entries)
        group.key: List<PayrollBonusCommissionEntry>.unmodifiable(group.value),
    });
  }

  static bool _validSourceReference(String value) =>
      value.trim().isNotEmpty &&
      !value.contains(RegExp(r'[\x00-\x1f\x7f]'));

  static bool _validEntry(PayrollBonusCommissionEntry entry) =>
      entry.companyId.trim().isNotEmpty &&
      entry.runId.trim().isNotEmpty &&
      entry.employeeId.trim().isNotEmpty &&
      _validSourceReference(entry.sourceReference) &&
      RegExp(r'^[A-Z]{3}$').hasMatch(entry.currency) &&
      entry.amountMinor > BigInt.zero &&
      entry.amountMinor <= maxAmountMinor;
}

