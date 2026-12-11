import 'package:hrpro_backend/src/application/nssf_eligibility_policy.dart';
import 'package:hrpro_backend/src/application/payroll_calculator.dart';
import 'package:test/test.dart';

DateTime date(String value) => DateTime.parse(value);

// Synthetic fixture values for testing policy behavior, not Lebanese legal rates.
NssfContributionPolicySnapshot policy({
  String currency = 'USD',
  String effectiveFrom = '2026-01-01',
  String legalReviewedOn = '2025-12-01',
  String legalReference = 'Synthetic test policy',
  String legalSourceUrl = 'https://example.test/nssf-policy',
  Set<String> eligibleEarningCodes = const {'base_salary'},
  int employeeRateBasisPoints = 500,
  int? employerRateBasisPoints = 1000,
  int? wageBaseCapMinor,
}) =>
    NssfContributionPolicySnapshot(
      currency: currency,
      effectiveFrom: date(effectiveFrom),
      legalReviewedOn: date(legalReviewedOn),
      legalReference: legalReference,
      legalSourceUrl: legalSourceUrl,
      eligibleEarningCodes: eligibleEarningCodes,
      employeeRateBasisPoints: employeeRateBasisPoints,
      employerRateBasisPoints: employerRateBasisPoints,
      wageBaseCapMinor: wageBaseCapMinor,
    );

List<NssfEligibilityAssessment> assess({
  bool hasRegistrationNumber = true,
  bool omitRegistrationDate = false,
  DateTime? registrationDate,
  DateTime? stoppedDate,
  DateTime? startsOn,
  DateTime? endsOn,
  Map<String, Map<String, BigInt>>? earningsByCurrencyAndCode,
  List<NssfContributionPolicySnapshot>? policies,
}) {
  return NssfEligibilityPolicy.evaluate(
      hasRegistrationNumber: hasRegistrationNumber,
      registrationDate: omitRegistrationDate
          ? null
          : registrationDate ?? date('2025-01-01'),
      stoppedDate: stoppedDate,
      startsOn: startsOn ?? date('2026-01-01'),
      endsOn: endsOn ?? date('2026-01-31'),
      earningsByCurrencyAndCode: earningsByCurrencyAndCode ?? {
        'USD': {'base_salary': BigInt.from(100000)},
      },
      policies: policies ?? [policy()],
    );
}

void main() {
  group('NSSF membership eligibility', () {
    test('does not assess an employee without a registration number', () {
      final result = assess(hasRegistrationNumber: false).single;

      expect(result.membershipStatus, NssfPayrollEligibility.notRegistered);
      expect(result.issue, isNull);
      expect(result.employeeContributionMinor, isNull);
      expect(result.employerContributionMinor, isNull);
    });

    test('rejects a registration number with no registration date', () {
      final result = assess(omitRegistrationDate: true).single;

      expect(result.membershipStatus, NssfPayrollEligibility.invalid);
      expect(result.employeeContributionMinor, isNull);
      expect(result.employerContributionMinor, isNull);
    });

    test('treats registration on period start and stop after period end as eligible', () {
      final result = assess(
        registrationDate: date('2026-01-01'),
        stoppedDate: date('2026-02-01'),
      ).single;

      expect(result.membershipStatus, NssfPayrollEligibility.eligible);
      expect(result.issue, isNull);
      expect(result.employeeContributionMinor, isNotNull);
      expect(result.employerContributionMinor, isNotNull);
    });

    test('requires a split when registration starts inside the payroll period', () {
      for (final registrationDate in [
        date('2026-01-15'),
        date('2026-01-31'),
      ]) {
        final result = assess(registrationDate: registrationDate).single;

        expect(
          result.membershipStatus,
          NssfPayrollEligibility.splitRequired,
          reason: '$registrationDate',
        );
        expect(result.employeeContributionMinor, isNull);
        expect(result.employerContributionMinor, isNull);
      }
    });

    test('requires a split when registration stops on or inside the period', () {
      for (final stoppedDate in [
        date('2026-01-01'),
        date('2026-01-15'),
        date('2026-01-31'),
      ]) {
        final result = assess(stoppedDate: stoppedDate).single;

        expect(result.membershipStatus, NssfPayrollEligibility.splitRequired);
        expect(result.employeeContributionMinor, isNull);
        expect(result.employerContributionMinor, isNull);
      }
    });

    test('rejects invalid date order and a registration after the period', () {
      final invalidPeriod = assess(
        startsOn: date('2026-02-01'),
        endsOn: date('2026-01-31'),
      ).single;
      final invalidMembership = assess(
        registrationDate: date('2026-02-01'),
      ).single;
      final reversedMembership = assess(
        registrationDate: date('2026-01-20'),
        stoppedDate: date('2026-01-19'),
      ).single;

      expect(invalidPeriod.membershipStatus, NssfPayrollEligibility.invalid);
      expect(invalidMembership.membershipStatus, NssfPayrollEligibility.notRegistered);
      expect(reversedMembership.membershipStatus, NssfPayrollEligibility.invalid);

      final stoppedBeforePeriod = assess(
        stoppedDate: date('2025-12-31'),
      ).single;
      expect(
        stoppedBeforePeriod.membershipStatus,
        NssfPayrollEligibility.notRegistered,
      );
    });
  });

  group('effective-dated and reviewed policy', () {
    test('uses a policy effective on period start or earlier', () {
      for (final effectiveFrom in ['2025-12-31', '2026-01-01']) {
        final result = assess(
          policies: [policy(effectiveFrom: effectiveFrom)],
        ).single;

        expect(result.issue, isNull, reason: effectiveFrom);
        expect(result.employeeContributionMinor, isNotNull);
        expect(result.employerContributionMinor, isNotNull);
      }
      final reviewOnStart = assess(
        policies: [policy(legalReviewedOn: '2026-01-01')],
      ).single;
      expect(reviewOnStart.issue, isNull);
      expect(reviewOnStart.employeeContributionMinor, isNotNull);
    });

    test('rejects policy changes after period start through period end', () {
      for (final effectiveFrom in ['2026-01-15', '2026-01-31']) {
        final result = assess(
          policies: [policy(effectiveFrom: effectiveFrom)],
        ).single;

        expect(
          result.issue,
          NssfEligibilityIssue.policyChangesDuringPeriod,
          reason: effectiveFrom,
        );
        expect(result.employeeContributionMinor, isNull);
        expect(result.employerContributionMinor, isNull);
      }
    });

    test('blocks currency without a policy effective at period start', () {
      final result = assess(policies: const []).single;

      expect(result.issue, NssfEligibilityIssue.policyRequired);
      expect(result.employeeContributionMinor, isNull);
      expect(result.employerContributionMinor, isNull);
    });

    test('requires a legal review dated no later than period start and a valid HTTPS source', () {
      for (final invalidPolicy in [
        policy(legalReviewedOn: '2026-01-02'),
        policy(legalReference: '  '),
        policy(legalSourceUrl: 'http://example.test/nssf-policy'),
        policy(legalSourceUrl: 'https://'),
      ]) {
        final result = assess(policies: [invalidPolicy]).single;

        expect(result.issue, NssfEligibilityIssue.policySourceInvalid);
        expect(result.employeeContributionMinor, isNull);
        expect(result.employerContributionMinor, isNull);
      }
    });

    test('blocks conflicting policies for the same currency and effective date', () {
      final result = assess(
        policies: [policy(), policy(employeeRateBasisPoints: 600)],
      ).single;

      expect(result.issue, NssfEligibilityIssue.conflictingPolicies);
      expect(result.employeeContributionMinor, isNull);
      expect(result.employerContributionMinor, isNull);
    });
  });

  group('separate employee and employer contributions', () {
    test('uses separately configured rates and reports independent amounts', () {
      // Deliberately synthetic rates for policy behavior, not legal rates.
      final result = assess(
        earningsByCurrencyAndCode: {
          'USD': {'base_salary': BigInt.from(100000)},
        },
        policies: [
          policy(employeeRateBasisPoints: 500, employerRateBasisPoints: 1000),
        ],
      ).single;

      expect(result.issue, isNull);
      expect(result.eligibleWagesMinor, BigInt.from(100000));
      expect(result.employeeContributionMinor, 5000);
      expect(result.employerContributionMinor, 10000);
    });

    test('applies an explicit wage cap to each separately configured rate', () {
      // Synthetic cap and rates only; the engine receives them as inputs.
      final result = assess(
        earningsByCurrencyAndCode: {
          'USD': {'base_salary': BigInt.from(100000)},
        },
        policies: [
          policy(
            employeeRateBasisPoints: 500,
            employerRateBasisPoints: 1000,
            wageBaseCapMinor: 40000,
          ),
        ],
      ).single;

      expect(result.eligibleWagesMinor, BigInt.from(100000));
      expect(result.employeeContributionMinor, 2000);
      expect(result.employerContributionMinor, 4000);
    });

    test('preserves explicit null cap without deriving a ceiling', () {
      final result = assess(
        earningsByCurrencyAndCode: {
          'USD': {'base_salary': BigInt.from(100000)},
        },
        policies: [policy(wageBaseCapMinor: null)],
      ).single;

      expect(result.issue, isNull);
      expect(result.eligibleWagesMinor, BigInt.from(100000));
      expect(result.employeeContributionMinor, 5000);
      expect(result.employerContributionMinor, 10000);
    });

    test('does not treat a missing employer rate as zero', () {
      final result = assess(
        policies: [policy(employerRateBasisPoints: null)],
      ).single;

      expect(result.issue, NssfEligibilityIssue.employerRateRequired);
      expect(result.employeeContributionMinor, 5000);
      expect(result.employerContributionMinor, isNull);
    });

    test('uses only explicitly eligible earning codes', () {
      final result = assess(
        earningsByCurrencyAndCode: {
          'USD': {
            'base_salary': BigInt.from(100000),
            'commission': BigInt.from(50000),
          },
        },
        policies: [policy(eligibleEarningCodes: {'base_salary'})],
      ).single;

      expect(result.eligibleWagesMinor, BigInt.from(100000));
      expect(result.employeeContributionMinor, 5000);
      expect(result.employerContributionMinor, 10000);
    });

    test('does not convert or combine USD and LBP', () {
      final results = assess(
        earningsByCurrencyAndCode: {
          'USD': {'base_salary': BigInt.from(100000)},
          'LBP': {'base_salary': BigInt.from(200000)},
        },
        policies: [
          policy(currency: 'USD', employeeRateBasisPoints: 500, employerRateBasisPoints: 1000),
          policy(currency: 'LBP', employeeRateBasisPoints: 250, employerRateBasisPoints: 750),
        ],
      );
      final byCurrency = {for (final result in results) result.currency: result};

      expect(byCurrency.keys, containsAll({'USD', 'LBP'}));
      expect(byCurrency['USD']!.eligibleWagesMinor, BigInt.from(100000));
      expect(byCurrency['USD']!.employeeContributionMinor, 5000);
      expect(byCurrency['USD']!.employerContributionMinor, 10000);
      expect(byCurrency['LBP']!.eligibleWagesMinor, BigInt.from(200000));
      expect(byCurrency['LBP']!.employeeContributionMinor, 5000);
      expect(byCurrency['LBP']!.employerContributionMinor, 15000);
    });
  });

  group('invalid input and arithmetic boundaries', () {
    test('rejects a malformed currency in the wage snapshot', () {
      final result = assess(
        earningsByCurrencyAndCode: {
          'usd': {'base_salary': BigInt.from(100000)},
        },
        policies: [policy(currency: 'usd')],
      ).single;

      expect(result.issue, NssfEligibilityIssue.invalidCurrency);
      expect(result.employeeContributionMinor, isNull);
      expect(result.employerContributionMinor, isNull);
    });

    test('rejects negative and overflowing wage snapshots', () {
      for (final amount in [
        -BigInt.one,
        BigInt.parse('9223372036854775808'),
      ]) {
        final result = assess(
          earningsByCurrencyAndCode: {
            'USD': {'base_salary': amount},
          },
          policies: [policy()],
        ).single;

        expect(result.issue, NssfEligibilityIssue.wageSnapshotInvalid);
        expect(result.employeeContributionMinor, isNull);
        expect(result.employerContributionMinor, isNull);
      }
    });

    test('rejects invalid policy rates and non-positive caps', () {
      for (final invalidPolicy in [
        policy(employeeRateBasisPoints: 10001),
        policy(employerRateBasisPoints: -1),
        policy(wageBaseCapMinor: 0),
      ]) {
        final result = assess(policies: [invalidPolicy]).single;

        expect(result.issue, NssfEligibilityIssue.calculationInvalid);
        expect(result.employeeContributionMinor, isNull);
        expect(result.employerContributionMinor, isNull);
      }
    });

    test('does not treat uncoded earnings as eligible wage input', () {
      final result = assess(
        earningsByCurrencyAndCode: {'USD': <String, BigInt>{}},
        policies: [policy()],
      ).single;

      expect(result.issue, isNull);
      expect(result.eligibleWagesMinor, BigInt.zero);
      expect(result.employeeContributionMinor, 0);
      expect(result.employerContributionMinor, 0);
    });
  });
}
