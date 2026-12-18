/// Pure request validation for the dormant F13 referral API.
///
/// This contract does not access the database, resolve candidate identity,
/// authorize an actor, or persist idempotency receipts. The infrastructure
/// layer validates `x-operation-id` with the project's existing helper. Any
/// future mutation still requires separately approved privacy and T089 gates.
final class RecruitmentReferralApiContract {
  const RecruitmentReferralApiContract._();

  /// Matches the largest version accepted by the T090 data transition seam.
  static const maxExpectedVersion = 2147483646;

  static const _transitionTargets = {
    'under_review',
    'accepted',
    'rejected',
    'withdrawn',
  };

  /// A create request carries no authority or candidate data. The identity
  /// source, when later approved, must be resolved only by the server.
  static ReferralCreateCommand parseCreate(Map<String, dynamic> body) {
    if (body.isNotEmpty) {
      throw const FormatException('Invalid referral create request.');
    }
    return const ReferralCreateCommand();
  }

  /// Accepts only the version precondition and requested target status.
  static ReferralTransitionCommand parseTransition(
    Map<String, dynamic> body,
  ) {
    if (body.length != 2 ||
        !body.containsKey('expected_version') ||
        !body.containsKey('to_status')) {
      throw const FormatException('Invalid referral transition request.');
    }

    final version = body['expected_version'];
    final status = body['to_status'];
    if (version is! int ||
        version < 1 ||
        version > maxExpectedVersion ||
        status is! String ||
        !_transitionTargets.contains(status)) {
      throw const FormatException('Invalid referral transition request.');
    }

    return ReferralTransitionCommand(
      expectedVersion: version,
      toStatus: status,
    );
  }

  /// Reports only the state graph. The caller must separately enforce that a
  /// withdrawal is made by the original referrer and that reviewers are not
  /// reviewing their own referrals.
  static bool canTransition(String from, String to) =>
      (from == 'submitted' &&
          (to == 'under_review' || to == 'withdrawn')) ||
      (from == 'under_review' &&
          (to == 'accepted' || to == 'rejected'));
}

final class ReferralCreateCommand {
  const ReferralCreateCommand();
}

final class ReferralTransitionCommand {
  const ReferralTransitionCommand({
    required this.expectedVersion,
    required this.toStatus,
  });

  final int expectedVersion;
  final String toStatus;
}
