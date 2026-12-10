import 'dart:io';

import 'package:hrpro_backend/src/application/candidate_portal_policy.dart';
import 'package:test/test.dart';

CandidatePortalPolicyInput approvedInput({
  bool portalEnabled = true,
  bool dependenciesReady = true,
  bool privacyApproved = true,
  bool purposeApproved = true,
  bool accessAuthorized = true,
  bool sameCompany = true,
  bool sameRecruitmentRequest = true,
  CandidatePortalInvitationStatus invitationStatus =
      CandidatePortalInvitationStatus.issued,
  CandidatePortalIdentityProofStatus identityProofStatus =
      CandidatePortalIdentityProofStatus.verified,
  CandidatePortalConsentStatus consentStatus =
      CandidatePortalConsentStatus.accepted,
}) =>
    CandidatePortalPolicyInput(
      portalEnabled: portalEnabled,
      dependenciesReady: dependenciesReady,
      privacyApproved: privacyApproved,
      purposeApproved: purposeApproved,
      accessAuthorized: accessAuthorized,
      sameCompany: sameCompany,
      sameRecruitmentRequest: sameRecruitmentRequest,
      invitationStatus: invitationStatus,
      identityProofStatus: identityProofStatus,
      consentStatus: consentStatus,
    );

void main() {
  group('CandidatePortalPolicy', () {
    test('defaults closed when portal configuration and evidence are absent', () {
      final decision = CandidatePortalPolicy.evaluate(
        const CandidatePortalPolicyInput(),
      );

      expect(decision.allowed, isFalse);
      expect(
        decision.denialReason,
        CandidatePortalAccessDenialReason.portalDisabled,
      );
    });

    test('denies each missing activation, dependency, privacy and access gate', () {
      final cases = <(
        String,
        CandidatePortalPolicyInput,
        CandidatePortalAccessDenialReason,
      )>[
        (
          'portal is disabled',
          approvedInput(portalEnabled: false),
          CandidatePortalAccessDenialReason.portalDisabled,
        ),
        (
          'T080/T081 dependencies are incomplete',
          approvedInput(dependenciesReady: false),
          CandidatePortalAccessDenialReason.dependenciesNotReady,
        ),
        (
          'privacy approval is absent',
          approvedInput(privacyApproved: false),
          CandidatePortalAccessDenialReason.privacyApprovalRequired,
        ),
        (
          'purpose is unapproved',
          approvedInput(purposeApproved: false),
          CandidatePortalAccessDenialReason.purposeNotApproved,
        ),
        (
          'access is unauthorized',
          approvedInput(accessAuthorized: false),
          CandidatePortalAccessDenialReason.accessNotAuthorized,
        ),
        (
          'company scope does not match',
          approvedInput(sameCompany: false),
          CandidatePortalAccessDenialReason.companyScopeMismatch,
        ),
        (
          'recruitment request scope does not match',
          approvedInput(sameRecruitmentRequest: false),
          CandidatePortalAccessDenialReason.recruitmentRequestScopeMismatch,
        ),
      ];

      for (final (description, input, expectedReason) in cases) {
        final decision = CandidatePortalPolicy.evaluate(input);
        expect(decision.allowed, isFalse, reason: description);
        expect(decision.denialReason, expectedReason, reason: description);
      }
    });

    test('denies every invitation state except an issued invitation', () {
      final cases = <(
        CandidatePortalInvitationStatus,
        CandidatePortalAccessDenialReason,
      )>[
        (
          CandidatePortalInvitationStatus.unknown,
          CandidatePortalAccessDenialReason.invitationUnavailable,
        ),
        (
          CandidatePortalInvitationStatus.expired,
          CandidatePortalAccessDenialReason.invitationExpired,
        ),
        (
          CandidatePortalInvitationStatus.revoked,
          CandidatePortalAccessDenialReason.invitationRevoked,
        ),
        (
          CandidatePortalInvitationStatus.consumed,
          CandidatePortalAccessDenialReason.invitationConsumed,
        ),
      ];

      for (final (status, expectedReason) in cases) {
        final decision = CandidatePortalPolicy.evaluate(
          approvedInput(invitationStatus: status),
        );
        expect(decision.allowed, isFalse);
        expect(decision.denialReason, expectedReason);
      }
    });

    test('requires verified identity proof', () {
      for (final (status, expectedReason) in [
        (
          CandidatePortalIdentityProofStatus.unknown,
          CandidatePortalAccessDenialReason.identityProofUnavailable,
        ),
        (
          CandidatePortalIdentityProofStatus.unverified,
          CandidatePortalAccessDenialReason.identityNotVerified,
        ),
      ]) {
        final decision = CandidatePortalPolicy.evaluate(
          approvedInput(identityProofStatus: status),
        );
        expect(decision.allowed, isFalse);
        expect(decision.denialReason, expectedReason);
      }
    });

    test('requires accepted and non-withdrawn consent', () {
      for (final (status, expectedReason) in [
        (
          CandidatePortalConsentStatus.unknown,
          CandidatePortalAccessDenialReason.consentUnavailable,
        ),
        (
          CandidatePortalConsentStatus.notAccepted,
          CandidatePortalAccessDenialReason.consentNotAccepted,
        ),
        (
          CandidatePortalConsentStatus.withdrawn,
          CandidatePortalAccessDenialReason.consentWithdrawn,
        ),
      ]) {
        final decision = CandidatePortalPolicy.evaluate(
          approvedInput(consentStatus: status),
        );
        expect(decision.allowed, isFalse);
        expect(decision.denialReason, expectedReason);
      }
    });

    test('allows access only when all gates and evidence are approved', () {
      final decision = CandidatePortalPolicy.evaluate(approvedInput());

      expect(decision.allowed, isTrue);
      expect(decision.denialReason, isNull);
    });

    test('policy input does not accept or expose candidate PII or raw tokens', () {
      final source = File(
        'lib/src/application/candidate_portal_policy.dart',
      ).readAsStringSync();

      for (final forbiddenField in [
        'email',
        'phone',
        'resume',
        'address',
        'rawToken',
        'candidateName',
      ]) {
        expect(source, isNot(contains(forbiddenField)));
      }
    });
  });
}
