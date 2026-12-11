import 'package:hrpro_backend/src/application/candidate_review_policy.dart';
import 'package:test/test.dart';

const _companyA = 'company-a';
const _companyB = 'company-b';
const _branchA = 'branch-a';
const _branchB = 'branch-b';

CandidateReviewRequest _request({
  String actorCompanyId = _companyA,
  String candidateCompanyId = _companyA,
  Set<String> actorBranchIds = const {_branchA},
  String? candidateBranchId = _branchA,
  bool hasCompanyWideScope = false,
  bool hasReadPermission = true,
  bool hasReviewPermission = true,
  bool hasArchivePermission = true,
  bool hasArchivedReadPermission = true,
  bool candidateArchived = false,
  bool hasConsentEvidence = true,
}) =>
    CandidateReviewRequest(
      actorCompanyId: actorCompanyId,
      candidateCompanyId: candidateCompanyId,
      actorBranchIds: actorBranchIds,
      candidateBranchId: candidateBranchId,
      hasCompanyWideScope: hasCompanyWideScope,
      hasReadPermission: hasReadPermission,
      hasReviewPermission: hasReviewPermission,
      hasArchivePermission: hasArchivePermission,
      hasArchivedReadPermission: hasArchivedReadPermission,
      candidateArchived: candidateArchived,
      hasConsentEvidence: hasConsentEvidence,
    );

CandidateReviewDecision _evaluate({
  CandidateReviewRequest? request,
  bool identitySchemaReady = true,
  bool privacyApproved = true,
}) =>
    CandidateReviewPolicy(
      identitySchemaReady: identitySchemaReady,
      privacyApproved: privacyApproved,
    ).evaluate(request ?? _request());

void main() {
  group('CandidateReviewPolicy (NOT RUN)', () {
    test('defaults fail closed before identity and privacy are ready', () {
      final result = const CandidateReviewPolicy().evaluate(_request());

      expect(result.canRead, isFalse);
      expect(result.canReview, isFalse);
      expect(result.canArchive, isFalse);
      expect(result.canReadArchived, isFalse);
      expect(result.canDelete, isFalse);
    });

    test('either missing identity schema or privacy approval denies access', () {
      for (final readiness in [
        (identitySchemaReady: false, privacyApproved: true),
        (identitySchemaReady: true, privacyApproved: false),
      ]) {
        final result = _evaluate(
          identitySchemaReady: readiness.identitySchemaReady,
          privacyApproved: readiness.privacyApproved,
        );

        expect(result.canRead, isFalse);
        expect(result.canReview, isFalse);
        expect(result.canArchive, isFalse);
        expect(result.canReadArchived, isFalse);
      }
    });

    test('missing consent evidence denies every candidate operation', () {
      final result = _evaluate(
        request: _request(hasConsentEvidence: false),
      );

      expect(result.canRead, isFalse);
      expect(result.canReview, isFalse);
      expect(result.canArchive, isFalse);
      expect(result.canReadArchived, isFalse);
      expect(result.canDelete, isFalse);
    });

    test('company mismatch denies access even when all permissions are present', () {
      final result = _evaluate(
        request: _request(candidateCompanyId: _companyB),
      );

      expect(result.canRead, isFalse);
      expect(result.canReview, isFalse);
      expect(result.canArchive, isFalse);
      expect(result.canReadArchived, isFalse);
    });

    test('branch-scoped access requires the candidate branch to be in scope', () {
      final denied = _evaluate(
        request: _request(candidateBranchId: _branchB),
      );
      expect(denied.canRead, isFalse);
      expect(denied.canReview, isFalse);
      expect(denied.canArchive, isFalse);

      final branchlessDenied = _evaluate(
        request: _request(candidateBranchId: null),
      );
      expect(branchlessDenied.canRead, isFalse);
      expect(branchlessDenied.canReview, isFalse);
      expect(branchlessDenied.canArchive, isFalse);
    });

    test('company-wide scope can cover branch and branchless records', () {
      for (final branch in <String?>[_branchB, null]) {
        final result = _evaluate(
          request: _request(
            candidateBranchId: branch,
            hasCompanyWideScope: true,
          ),
        );

        expect(result.canRead, isTrue);
        expect(result.canReview, isTrue);
        expect(result.canArchive, isTrue);
      }
    });

    test('read, review, and archive each require their explicit permission', () {
      final noRead = _evaluate(
        request: _request(hasReadPermission: false),
      );
      expect(noRead.canRead, isFalse);

      final noReview = _evaluate(
        request: _request(hasReviewPermission: false),
      );
      expect(noReview.canReview, isFalse);

      final noArchive = _evaluate(
        request: _request(hasArchivePermission: false),
      );
      expect(noArchive.canArchive, isFalse);
    });

    test('an authorized in-scope active record may be read, reviewed, archived', () {
      final result = _evaluate();

      expect(result.canRead, isTrue);
      expect(result.canReview, isTrue);
      expect(result.canArchive, isTrue);
      expect(result.canDelete, isFalse);
    });

    test('archived records require explicit archived-read permission', () {
      final denied = _evaluate(
        request: _request(
          candidateArchived: true,
          hasArchivedReadPermission: false,
        ),
      );
      expect(denied.canRead, isFalse);
      expect(denied.canReadArchived, isFalse);

      final allowed = _evaluate(
        request: _request(candidateArchived: true),
      );
      expect(allowed.canRead, isTrue);
      expect(allowed.canReadArchived, isTrue);
      expect(allowed.canReview, isFalse);
      expect(allowed.canArchive, isFalse);
      expect(allowed.canDelete, isFalse);
    });

    test('archiving is non-destructive and deletion is never allowed', () {
      final result = _evaluate();

      expect(result.canArchive, isTrue);
      expect(result.canDelete, isFalse);
    });
  });
}
