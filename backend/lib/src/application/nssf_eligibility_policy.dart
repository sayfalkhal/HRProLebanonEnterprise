import 'payroll_calculator.dart'
    show
        NssfPayrollEligibility,
        nssfEmployeeContributionMinor,
        nssfPayrollEligibility;

/// A policy snapshot that was reviewed and recorded for one currency.
///
/// Rates, earning codes, caps, dates, and legal source are inputs. This type
/// does not provide Lebanese legal values or infer a cap when it is null.
final class NssfContributionPolicySnapshot {
  const NssfContributionPolicySnapshot({
    required this.currency,
    required this.effectiveFrom,
    required this.legalReviewedOn,
    required this.legalReference,
    required this.legalSourceUrl,
    required this.eligibleEarningCodes,
    required this.employeeRateBasisPoints,
    required this.employerRateBasisPoints,
    required this.wageBaseCapMinor,
  });

  final String currency;
  final DateTime effectiveFrom;
  final DateTime legalReviewedOn;
  final String legalReference;
  final String legalSourceUrl;
  final Set<String> eligibleEarningCodes;
  final int employeeRateBasisPoints;
  final int? employerRateBasisPoints;
  final int? wageBaseCapMinor;
}

enum NssfEligibilityIssue {
  policyRequired,
  policyChangesDuringPeriod,
  policySourceInvalid,
  employerRateRequired,
  wageSnapshotInvalid,
  calculationInvalid,
  invalidCurrency,
  conflictingPolicies,
}

/// Eligibility and separately calculated contribution amounts for a currency.
/// Null amounts mean the assessment did not authorize a contribution result.
final class NssfEligibilityAssessment {
  const NssfEligibilityAssessment({
    required this.currency,
    required this.membershipStatus,
    required this.issue,
    required this.eligibleWagesMinor,
    required this.employeeContributionMinor,
    required this.employerContributionMinor,
  });

  final String currency;
  final NssfPayrollEligibility membershipStatus;
  final NssfEligibilityIssue? issue;
  final BigInt? eligibleWagesMinor;
  final int? employeeContributionMinor;
  final int? employerContributionMinor;
}

/// Evaluates NSSF membership and recorded contribution policy snapshots.
///
/// This remains a pure policy layer. Callers supply employee earnings already
/// grouped by currency and code, and must pass trusted registration and policy
/// data. Mid-period registration or policy changes are reported for explicit
/// handling; no prorating or legal rule is inferred here.
final class NssfEligibilityPolicy {
  NssfEligibilityPolicy._();

  static final BigInt _maxMinor = BigInt.parse('9223372036854775807');

  /// Returns one assessment for every currency present in the wage snapshot.
  ///
  /// Employee and employer contributions use the same explicit eligible wage
  /// amount and cap, but their rates and outputs remain separate. A missing
  /// employer rate leaves that output null and reports [NssfEligibilityIssue.employerRateRequired].
  static List<NssfEligibilityAssessment> evaluate({
    required bool hasRegistrationNumber,
    required DateTime? registrationDate,
    required DateTime? stoppedDate,
    required DateTime startsOn,
    required DateTime endsOn,
    required Map<String, Map<String, BigInt>> earningsByCurrencyAndCode,
    required List<NssfContributionPolicySnapshot> policies,
  }) {
    final membershipStatus = nssfPayrollEligibility(
      hasRegistrationNumber: hasRegistrationNumber,
      registrationDate: registrationDate,
      stoppedDate: stoppedDate,
      startsOn: startsOn,
      endsOn: endsOn,
    );

    final results = <NssfEligibilityAssessment>[];
    for (final wageEntry in earningsByCurrencyAndCode.entries) {
      final currency = wageEntry.key;
      if (membershipStatus != NssfPayrollEligibility.eligible) {
        results.add(
          NssfEligibilityAssessment(
            currency: currency,
            membershipStatus: membershipStatus,
            issue: null,
            eligibleWagesMinor: null,
            employeeContributionMinor: null,
            employerContributionMinor: null,
          ),
        );
        continue;
      }

      if (!_validCurrency(currency)) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.invalidCurrency,
        ));
        continue;
      }

      final wagesByCode = wageEntry.value;
      if (wagesByCode.values.any((amount) => amount.isNegative)) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.wageSnapshotInvalid,
        ));
        continue;
      }

      final currencyPolicies = policies
          .where((policy) => policy.currency == currency)
          .toList(growable: false);
      final policyChangeDuringPeriod = currencyPolicies.any(
        (policy) =>
            policy.effectiveFrom.isAfter(startsOn) &&
            !policy.effectiveFrom.isAfter(endsOn),
      );
      if (policyChangeDuringPeriod) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.policyChangesDuringPeriod,
        ));
        continue;
      }

      final effectivePolicies = currencyPolicies
          .where((policy) => !policy.effectiveFrom.isAfter(startsOn))
          .toList();
      if (effectivePolicies.isEmpty) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.policyRequired,
        ));
        continue;
      }
      effectivePolicies.sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));
      final policy = effectivePolicies.first;
      if (effectivePolicies.length > 1 &&
          effectivePolicies[0].effectiveFrom == effectivePolicies[1].effectiveFrom) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.conflictingPolicies,
        ));
        continue;
      }
      if (!_validPolicySource(policy, startsOn: startsOn)) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.policySourceInvalid,
        ));
        continue;
      }
      if (!_validContributionPolicyValues(policy)) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.calculationInvalid,
        ));
        continue;
      }

      var eligibleWages = BigInt.zero;
      for (final earning in wagesByCode.entries) {
        if (policy.eligibleEarningCodes.contains(earning.key)) {
          eligibleWages += earning.value;
        }
      }
      if (eligibleWages > _maxMinor) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.wageSnapshotInvalid,
        ));
        continue;
      }

      final eligibleWagesMinor = eligibleWages.toInt();
      final employeeContribution = nssfEmployeeContributionMinor(
        eligibleWagesMinor: eligibleWagesMinor,
        employeeRateBasisPoints: policy.employeeRateBasisPoints,
        wageBaseCapMinor: policy.wageBaseCapMinor,
      );
      if (employeeContribution == null) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.calculationInvalid,
          eligibleWagesMinor: eligibleWages,
        ));
        continue;
      }

      final employerRate = policy.employerRateBasisPoints;
      if (employerRate == null) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.employerRateRequired,
          eligibleWagesMinor: eligibleWages,
          employeeContributionMinor: employeeContribution,
        ));
        continue;
      }
      final employerContribution = nssfEmployeeContributionMinor(
        eligibleWagesMinor: eligibleWagesMinor,
        employeeRateBasisPoints: employerRate,
        wageBaseCapMinor: policy.wageBaseCapMinor,
      );
      if (employerContribution == null) {
        results.add(_assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          issue: NssfEligibilityIssue.calculationInvalid,
          eligibleWagesMinor: eligibleWages,
        ));
        continue;
      }
      results.add(
        _assessment(
          currency: currency,
          membershipStatus: membershipStatus,
          eligibleWagesMinor: eligibleWages,
          employeeContributionMinor: employeeContribution,
          employerContributionMinor: employerContribution,
        ),
      );
    }
    return List.unmodifiable(results);
  }

  static NssfEligibilityAssessment _assessment({
    required String currency,
    required NssfPayrollEligibility membershipStatus,
    NssfEligibilityIssue? issue,
    BigInt? eligibleWagesMinor,
    int? employeeContributionMinor,
    int? employerContributionMinor,
  }) => NssfEligibilityAssessment(
    currency: currency,
    membershipStatus: membershipStatus,
    issue: issue,
    eligibleWagesMinor: eligibleWagesMinor,
    employeeContributionMinor: employeeContributionMinor,
    employerContributionMinor: employerContributionMinor,
  );

  static bool _validPolicySource(
    NssfContributionPolicySnapshot policy, {
    required DateTime startsOn,
  }) {
    final source = Uri.tryParse(policy.legalSourceUrl.trim());
    return _validCurrency(policy.currency) &&
        policy.eligibleEarningCodes.isNotEmpty &&
        policy.eligibleEarningCodes.length <= 80 &&
        policy.eligibleEarningCodes.every(
          (code) => RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(code),
        ) &&
        policy.legalReference.trim().isNotEmpty &&
        policy.legalReference.trim().length <= 240 &&
        policy.legalSourceUrl.trim().length <= 1000 &&
        !policy.legalReviewedOn.isAfter(startsOn) &&
        source != null &&
        source.scheme == 'https' &&
        source.host.isNotEmpty &&
        source.userInfo.isEmpty;
  }

  static bool _validContributionPolicyValues(
    NssfContributionPolicySnapshot policy,
  ) =>
      policy.employeeRateBasisPoints >= 0 &&
      policy.employeeRateBasisPoints <= 10000 &&
      (policy.employerRateBasisPoints == null ||
          (policy.employerRateBasisPoints! >= 0 &&
              policy.employerRateBasisPoints! <= 10000)) &&
      (policy.wageBaseCapMinor == null || policy.wageBaseCapMinor! > 0);

  static bool _validCurrency(String currency) =>
      RegExp(r'^[A-Z]{3}$').hasMatch(currency);
}
