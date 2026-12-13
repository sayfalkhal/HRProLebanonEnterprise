import 'package:hrpro_backend/src/application/recruitment_referral_state.dart';
import 'package:test/test.dart';

void main() {
  group('recruitment referral submission eligibility', () {
    test('requires an active employee linked to a user in the company', () {
      expect(
        canSubmitRecruitmentReferral(
          requestIsOpen: true,
          isActiveEmployee: true,
          isLinkedToUser: true,
          isInCompany: true,
        ),
        isTrue,
      );
      for (final ineligible in [
        (
          requestIsOpen: false,
          isActiveEmployee: true,
          isLinkedToUser: true,
          isInCompany: true,
        ),
        (
          requestIsOpen: true,
          isActiveEmployee: false,
          isLinkedToUser: true,
          isInCompany: true,
        ),
        (
          requestIsOpen: true,
          isActiveEmployee: true,
          isLinkedToUser: false,
          isInCompany: true,
        ),
        (
          requestIsOpen: true,
          isActiveEmployee: true,
          isLinkedToUser: true,
          isInCompany: false,
        ),
      ]) {
        expect(
          canSubmitRecruitmentReferral(
            requestIsOpen: ineligible.requestIsOpen,
            isActiveEmployee: ineligible.isActiveEmployee,
            isLinkedToUser: ineligible.isLinkedToUser,
            isInCompany: ineligible.isInCompany,
          ),
          isFalse,
        );
      }
    });
  });

  group('recruitment referral transitions', () {
    const openRequest = true;
    const referrer = true;
    const manager = true;

    RecruitmentReferralState transition({
      required RecruitmentReferralState current,
      required RecruitmentReferralState requested,
      bool requestIsOpen = openRequest,
      bool actorIsReferrer = false,
      bool actorCanManage = manager,
    }) =>
        nextRecruitmentReferralState(
          current: current,
          requested: requested,
          requestIsOpen: requestIsOpen,
          actorIsReferrer: actorIsReferrer,
          actorCanManage: actorCanManage,
        );

    test('allows submitted to under review and then a decision', () {
      expect(
        transition(
          current: RecruitmentReferralState.submitted,
          requested: RecruitmentReferralState.underReview,
        ),
        RecruitmentReferralState.underReview,
      );
      for (final decision in [
        RecruitmentReferralState.accepted,
        RecruitmentReferralState.rejected,
      ]) {
        expect(
          transition(
            current: RecruitmentReferralState.underReview,
            requested: decision,
          ),
          decision,
        );
      }
    });

    test('requires under review before acceptance or rejection', () {
      for (final decision in [
        RecruitmentReferralState.accepted,
        RecruitmentReferralState.rejected,
      ]) {
        expect(
          () => transition(
            current: RecruitmentReferralState.submitted,
            requested: decision,
          ),
          throwsA(
            isA<RecruitmentReferralTransitionDenied>().having(
              (error) => error.reason,
              'reason',
              RecruitmentReferralTransitionFailure.invalidTransition,
            ),
          ),
        );
      }
    });

    test('allows the referrer to withdraw only while submitted', () {
      expect(
        transition(
          current: RecruitmentReferralState.submitted,
          requested: RecruitmentReferralState.withdrawn,
          actorIsReferrer: referrer,
          actorCanManage: false,
        ),
        RecruitmentReferralState.withdrawn,
      );
      expect(
        () => transition(
          current: RecruitmentReferralState.underReview,
          requested: RecruitmentReferralState.withdrawn,
          actorIsReferrer: referrer,
          actorCanManage: false,
        ),
        throwsA(isA<RecruitmentReferralTransitionDenied>()),
      );
      for (final terminal in [
        RecruitmentReferralState.accepted,
        RecruitmentReferralState.rejected,
      ]) {
        expect(
          () => transition(
            current: terminal,
            requested: RecruitmentReferralState.withdrawn,
            actorIsReferrer: referrer,
            actorCanManage: false,
          ),
          throwsA(
            isA<RecruitmentReferralTransitionDenied>().having(
              (error) => error.reason,
              'reason',
              RecruitmentReferralTransitionFailure.invalidTransition,
            ),
          ),
        );
      }
      expect(
        () => transition(
          current: RecruitmentReferralState.submitted,
          requested: RecruitmentReferralState.withdrawn,
          actorCanManage: manager,
        ),
        throwsA(isA<RecruitmentReferralTransitionDenied>()),
      );
    });

    test('rejects a referrer reviewing their own referral', () {
      expect(
        () => transition(
          current: RecruitmentReferralState.submitted,
          requested: RecruitmentReferralState.underReview,
          actorIsReferrer: referrer,
          actorCanManage: manager,
        ),
        throwsA(
          isA<RecruitmentReferralTransitionDenied>().having(
            (error) => error.reason,
            'reason',
            RecruitmentReferralTransitionFailure.selfReview,
          ),
        ),
      );
    });

    test('rejects all transitions when the request is closed', () {
      for (final current in RecruitmentReferralState.values) {
        expect(
          () => transition(
            current: current,
            requested: RecruitmentReferralState.underReview,
            requestIsOpen: false,
          ),
          throwsA(
            isA<RecruitmentReferralTransitionDenied>().having(
              (error) => error.reason,
              'reason',
              RecruitmentReferralTransitionFailure.requestClosed,
            ),
          ),
        );
      }
    });

    test('rejects unauthorized review and terminal state changes', () {
      expect(
        () => transition(
          current: RecruitmentReferralState.submitted,
          requested: RecruitmentReferralState.underReview,
          actorCanManage: false,
        ),
        throwsA(isA<RecruitmentReferralTransitionDenied>()),
      );
      for (final terminal in [
        RecruitmentReferralState.accepted,
        RecruitmentReferralState.rejected,
        RecruitmentReferralState.withdrawn,
      ]) {
        expect(
          () => transition(
            current: terminal,
            requested: RecruitmentReferralState.underReview,
          ),
          throwsA(isA<RecruitmentReferralTransitionDenied>()),
        );
      }
      for (final current in [
        RecruitmentReferralState.accepted,
        RecruitmentReferralState.rejected,
        RecruitmentReferralState.withdrawn,
      ]) {
        for (final requested in [
          RecruitmentReferralState.accepted,
          RecruitmentReferralState.rejected,
          RecruitmentReferralState.withdrawn,
        ]) {
          expect(
            () => transition(current: current, requested: requested),
            throwsA(isA<RecruitmentReferralTransitionDenied>()),
          );
        }
      }
    });

    test('HR progression does not depend on the referrer remaining active', () {
      // Referrer eligibility is checked at submission. There is deliberately
      // no referrer status input to HR transition validation.
      expect(
        transition(
          current: RecruitmentReferralState.submitted,
          requested: RecruitmentReferralState.underReview,
        ),
        RecruitmentReferralState.underReview,
      );
      expect(
        transition(
          current: RecruitmentReferralState.underReview,
          requested: RecruitmentReferralState.accepted,
        ),
        RecruitmentReferralState.accepted,
      );
    });
  });
}
