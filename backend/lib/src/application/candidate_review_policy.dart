/// Trusted request context for evaluating a candidate review action.
///
/// Permission, scope, consent, and archive facts must be resolved by the
/// server from authenticated state and persisted records. They must never be
/// accepted from candidate- or employee-supplied request fields.
final class CandidateReviewRequest {
  const CandidateReviewRequest({
    required this.actorCompanyId,
    required this.candidateCompanyId,
    required this.actorBranchIds,
    required this.candidateBranchId,
    required this.hasCompanyWideScope,
    required this.hasReadPermission,
    required this.hasReviewPermission,
    required this.hasArchivePermission,
    required this.hasArchivedReadPermission,
    required this.candidateArchived,
    required this.hasConsentEvidence,
  });

  final String actorCompanyId;
  final String candidateCompanyId;
  final Set<String> actorBranchIds;
  final String? candidateBranchId;
  final bool hasCompanyWideScope;
  final bool hasReadPermission;
  final bool hasReviewPermission;
  final bool hasArchivePermission;
  final bool hasArchivedReadPermission;
  final bool candidateArchived;
  final bool hasConsentEvidence;
}

/// Capabilities returned by the candidate review policy.
///
/// Archiving is a non-destructive access decision. This policy never permits
/// deletion and does not define a retention period.
final class CandidateReviewDecision {
  const CandidateReviewDecision({
    required this.canRead,
    required this.canReview,
    required this.canArchive,
    required this.canReadArchived,
  });

  final bool canRead;
  final bool canReview;
  final bool canArchive;
  final bool canReadArchived;

  bool get canDelete => false;
}

/// Pure, fail-closed access policy for candidate review and archival actions.
///
/// Identity readiness and privacy approval are explicit feature gates. They
/// default to false and must come from trusted server configuration. This
/// class performs no reads or writes and is not, by itself, a route or database
/// authorization boundary.
final class CandidateReviewPolicy {
  const CandidateReviewPolicy({
    this.identitySchemaReady = false,
    this.privacyApproved = false,
  });

  final bool identitySchemaReady;
  final bool privacyApproved;

  CandidateReviewDecision evaluate(CandidateReviewRequest request) {
    final sameCompany =
        request.actorCompanyId.isNotEmpty &&
        request.actorCompanyId == request.candidateCompanyId;
    final branchInScope =
        request.hasCompanyWideScope ||
        (request.candidateBranchId != null &&
            request.actorBranchIds.contains(request.candidateBranchId));
    final commonGate =
        identitySchemaReady &&
        privacyApproved &&
        request.hasConsentEvidence &&
        sameCompany &&
        branchInScope;

    final canReadArchived =
        commonGate &&
        request.candidateArchived &&
        request.hasReadPermission &&
        request.hasArchivedReadPermission;
    final canRead =
        commonGate &&
        request.hasReadPermission &&
        (!request.candidateArchived || request.hasArchivedReadPermission);
    final canReview =
        canRead && !request.candidateArchived && request.hasReviewPermission;
    final canArchive =
        canRead && !request.candidateArchived && request.hasArchivePermission;

    return CandidateReviewDecision(
      canRead: canRead,
      canReview: canReview,
      canArchive: canArchive,
      canReadArchived: canReadArchived,
    );
  }
}
