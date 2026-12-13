/// The lifecycle of one recruitment referral.
///
/// This module is deliberately independent of persistence, HTTP, and identity
/// records. Callers create at most one row per referral and use
/// [nextRecruitmentReferralState] to validate every requested state change.
enum RecruitmentReferralState {
  submitted,
  underReview,
  accepted,
  rejected,
  withdrawn,
}

enum RecruitmentReferralTransitionFailure {
  requestClosed,
  notAuthorized,
  selfReview,
  invalidTransition,
}

final class RecruitmentReferralTransitionDenied implements Exception {
  const RecruitmentReferralTransitionDenied(this.reason);

  final RecruitmentReferralTransitionFailure reason;

  @override
  String toString() => 'Recruitment referral transition denied: $reason';
}

/// Returns whether a referrer may submit a referral in the current context.
///
/// This is a submission-time check. Callers must not reapply it to HR review
/// transitions: a referrer's later employment-status change does not stop an
/// already-submitted referral from progressing.
bool canSubmitRecruitmentReferral({
  required bool requestIsOpen,
  required bool isActiveEmployee,
  required bool isLinkedToUser,
  required bool isInCompany,
}) =>
    requestIsOpen && isActiveEmployee && isLinkedToUser && isInCompany;

/// Validates a single transition and returns its destination state.
///
/// The caller supplies already-established authorization facts; this function
/// does not inspect users, employees, companies, candidates, or requests.
/// Referrers may withdraw only their own submitted referral. HR managers may
/// move referrals from submitted to under review, then decide accepted or
/// rejected. A referrer cannot review their own referral. A closed request
/// rejects all transitions. Terminal states cannot be reopened.
RecruitmentReferralState nextRecruitmentReferralState({
  required RecruitmentReferralState current,
  required RecruitmentReferralState requested,
  required bool requestIsOpen,
  required bool actorIsReferrer,
  required bool actorCanManage,
}) {
  if (!requestIsOpen) {
    throw const RecruitmentReferralTransitionDenied(
      RecruitmentReferralTransitionFailure.requestClosed,
    );
  }

  if (actorIsReferrer && requested == RecruitmentReferralState.withdrawn) {
    if (current == RecruitmentReferralState.submitted) return requested;
    throw const RecruitmentReferralTransitionDenied(
      RecruitmentReferralTransitionFailure.invalidTransition,
    );
  }

  if (!actorCanManage) {
    throw const RecruitmentReferralTransitionDenied(
      RecruitmentReferralTransitionFailure.notAuthorized,
    );
  }
  if (actorIsReferrer) {
    throw const RecruitmentReferralTransitionDenied(
      RecruitmentReferralTransitionFailure.selfReview,
    );
  }

  final allowed = switch (current) {
    RecruitmentReferralState.submitted =>
      requested == RecruitmentReferralState.underReview,
    RecruitmentReferralState.underReview =>
      requested == RecruitmentReferralState.accepted ||
          requested == RecruitmentReferralState.rejected,
    RecruitmentReferralState.accepted ||
    RecruitmentReferralState.rejected ||
    RecruitmentReferralState.withdrawn => false,
  };
  if (!allowed) {
    throw const RecruitmentReferralTransitionDenied(
      RecruitmentReferralTransitionFailure.invalidTransition,
    );
  }
  return requested;
}
