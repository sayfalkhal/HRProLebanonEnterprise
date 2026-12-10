/// Invitation state supplied by a trusted server-side validator.
///
/// This value contains no invitation token or candidate information. An
/// [issued] invitation is eligible for the remaining policy checks; all
/// terminal and unknown states are denied.
enum CandidatePortalInvitationStatus {
  unknown,
  issued,
  expired,
  revoked,
  consumed,
}

/// Result of the approved identity-proof process for the candidate.
enum CandidatePortalIdentityProofStatus {
  unknown,
  unverified,
  verified,
}

/// Current consent state, established from the approved consent record.
enum CandidatePortalConsentStatus {
  unknown,
  notAccepted,
  accepted,
  withdrawn,
}

/// Stable, non-sensitive reason why candidate portal access was denied.
enum CandidatePortalAccessDenialReason {
  portalDisabled,
  dependenciesNotReady,
  privacyApprovalRequired,
  purposeNotApproved,
  accessNotAuthorized,
  companyScopeMismatch,
  recruitmentRequestScopeMismatch,
  invitationUnavailable,
  invitationExpired,
  invitationRevoked,
  invitationConsumed,
  identityProofUnavailable,
  identityNotVerified,
  consentUnavailable,
  consentNotAccepted,
  consentWithdrawn,
}

/// The trusted, already-validated facts required to consider portal access.
///
/// This input intentionally accepts no candidate identifier, PII, free-form
/// value, or raw invitation token. Every boolean gate defaults to false and
/// every evidence status defaults to [CandidatePortalInvitationStatus.unknown],
/// [CandidatePortalIdentityProofStatus.unknown], or
/// [CandidatePortalConsentStatus.unknown], so an omitted fact denies access.
/// Callers must establish these facts from the approved F10 identity and
/// consent services and the invitation validator; this class does not read or
/// persist those records.
final class CandidatePortalPolicyInput {
  const CandidatePortalPolicyInput({
    this.portalEnabled = false,
    this.dependenciesReady = false,
    this.privacyApproved = false,
    this.purposeApproved = false,
    this.accessAuthorized = false,
    this.sameCompany = false,
    this.sameRecruitmentRequest = false,
    this.invitationStatus = CandidatePortalInvitationStatus.unknown,
    this.identityProofStatus = CandidatePortalIdentityProofStatus.unknown,
    this.consentStatus = CandidatePortalConsentStatus.unknown,
  });

  /// Explicit release switch. It remains false until owners approve activation.
  final bool portalEnabled;

  /// True only when both T080 identity/consent and T081 invitation gates are
  /// implemented and approved for this deployment.
  final bool dependenciesReady;

  /// True only after approval of the controller, notice text and version,
  /// consent evidence configuration, and retention/destruction policy.
  final bool privacyApproved;

  /// True only when the request-bound operation and its processing purpose are
  /// explicitly approved and enforced by the trusted caller. T080's reference
  /// scaffold alone does not bind purpose or operation.
  final bool purposeApproved;

  /// Authorization established by the trusted caller for this operation.
  final bool accessAuthorized;

  /// Result of server-side company scoping; cross-company access is denied.
  final bool sameCompany;

  /// Result of server-side request scoping; an invitation cannot be used for
  /// another recruitment request, even within the same company.
  final bool sameRecruitmentRequest;

  final CandidatePortalInvitationStatus invitationStatus;
  final CandidatePortalIdentityProofStatus identityProofStatus;
  final CandidatePortalConsentStatus consentStatus;
}

/// Access decision returned by [CandidatePortalPolicy.evaluate].
final class CandidatePortalPolicyDecision {
  const CandidatePortalPolicyDecision._({
    required this.allowed,
    required this.denialReason,
  });

  const CandidatePortalPolicyDecision.allow()
      : this._(allowed: true, denialReason: null);

  const CandidatePortalPolicyDecision.deny(
    CandidatePortalAccessDenialReason reason,
  ) : this._(allowed: false, denialReason: reason);

  final bool allowed;
  final CandidatePortalAccessDenialReason? denialReason;
}

/// Pure, closed-by-default policy for candidate portal access.
///
/// The caller must obtain every input fact from trusted, company- and
/// request-scoped services. This policy only evaluates trusted predicate
/// results: it does not verify identity, authorize a user, validate or
/// consume invitations, read data, or validate consent itself. The
/// dependencies gate represents integrated and approved T080/T081 services;
/// privacy and purpose gates must represent approved controller, notice and
/// consent version, retention/destruction, and request-bound operation and
/// purpose enforcement. It must not be used to enable a route or store
/// candidate data while those decisions or dependencies are incomplete.
abstract final class CandidatePortalPolicy {
  static CandidatePortalPolicyDecision evaluate(
    CandidatePortalPolicyInput input,
  ) {
    if (!input.portalEnabled) {
      return const CandidatePortalPolicyDecision.deny(
        CandidatePortalAccessDenialReason.portalDisabled,
      );
    }
    if (!input.dependenciesReady) {
      return const CandidatePortalPolicyDecision.deny(
        CandidatePortalAccessDenialReason.dependenciesNotReady,
      );
    }
    if (!input.privacyApproved) {
      return const CandidatePortalPolicyDecision.deny(
        CandidatePortalAccessDenialReason.privacyApprovalRequired,
      );
    }
    if (!input.purposeApproved) {
      return const CandidatePortalPolicyDecision.deny(
        CandidatePortalAccessDenialReason.purposeNotApproved,
      );
    }
    if (!input.accessAuthorized) {
      return const CandidatePortalPolicyDecision.deny(
        CandidatePortalAccessDenialReason.accessNotAuthorized,
      );
    }
    if (!input.sameCompany) {
      return const CandidatePortalPolicyDecision.deny(
        CandidatePortalAccessDenialReason.companyScopeMismatch,
      );
    }
    if (!input.sameRecruitmentRequest) {
      return const CandidatePortalPolicyDecision.deny(
        CandidatePortalAccessDenialReason.recruitmentRequestScopeMismatch,
      );
    }

    final invitationFailure = switch (input.invitationStatus) {
      CandidatePortalInvitationStatus.unknown =>
        CandidatePortalAccessDenialReason.invitationUnavailable,
      CandidatePortalInvitationStatus.issued => null,
      CandidatePortalInvitationStatus.expired =>
        CandidatePortalAccessDenialReason.invitationExpired,
      CandidatePortalInvitationStatus.revoked =>
        CandidatePortalAccessDenialReason.invitationRevoked,
      CandidatePortalInvitationStatus.consumed =>
        CandidatePortalAccessDenialReason.invitationConsumed,
    };
    if (invitationFailure != null) {
      return CandidatePortalPolicyDecision.deny(invitationFailure);
    }

    final identityFailure = switch (input.identityProofStatus) {
      CandidatePortalIdentityProofStatus.unknown =>
        CandidatePortalAccessDenialReason.identityProofUnavailable,
      CandidatePortalIdentityProofStatus.unverified =>
        CandidatePortalAccessDenialReason.identityNotVerified,
      CandidatePortalIdentityProofStatus.verified => null,
    };
    if (identityFailure != null) {
      return CandidatePortalPolicyDecision.deny(identityFailure);
    }

    final consentFailure = switch (input.consentStatus) {
      CandidatePortalConsentStatus.unknown =>
        CandidatePortalAccessDenialReason.consentUnavailable,
      CandidatePortalConsentStatus.notAccepted =>
        CandidatePortalAccessDenialReason.consentNotAccepted,
      CandidatePortalConsentStatus.accepted => null,
      CandidatePortalConsentStatus.withdrawn =>
        CandidatePortalAccessDenialReason.consentWithdrawn,
    };
    if (consentFailure != null) {
      return CandidatePortalPolicyDecision.deny(consentFailure);
    }

    return const CandidatePortalPolicyDecision.allow();
  }
}
