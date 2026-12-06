# F42 identity-bound self-service UI coverage

**Source dependencies:** W2 PR #580 at
`deadc48cde206852e139d53fa93738e7f1c5b9cb` (based on locked choices PR #584),
and W2 PR #614 at `7c7b9f10dd39dc41d7fbdd57344a7efbd895f150` (merged into B010
at `4f7d0d8cd0342f9d9fed2c435649dced4afba53b`), and W2 PR #620 at
`736495a9b29a786132427debd981574ef9cbc922` (merged into B010 at
`1f91845d57a15fcdc2869737ea149aa639496c7d`), and PR #622 at
`48e58b945445f0f19d64d2fea151cd24687f57af` (merged into B010 at
`8740495982241798303715f6b4f00ab692d4b1c1`), and draft PR #623 at
`8873c7b3e4a9a66254325eeb0555be29f05f12e1` for rejected-correction
capability coverage. Current audit base:
`batch/B010@8740495982241798303715f6b4f00ab692d4b1c1`. All widget and source
assertions are **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Locale coverage | AR/EN/FR localize all known claim statuses and draft actions/history event labels. | NOT RUN |
| Rejected correction capability | On a rejected claim, show correction only when server `can_correct` is true; preserve resubmit visibility solely from `can_resubmit`. | NOT RUN |
| Saved category unavailable | If a revision contains a category ID absent from the authorized choices, detail shows localized “Unavailable” without showing the raw ID. | NOT RUN |
| Self-service review-cycle history | Authorized detail shows localized cycle/step outcomes, including a null/pending decision, reasons, and timestamps while omitting reviewer and actor IDs for decided and pending steps. | NOT RUN |
| No category value | `my_expense_claims_category_fallback_source_test.dart` pins null/empty category IDs to the em dash placeholder and nonempty unavailable IDs to localized “Unavailable”. | NOT RUN |
| Self-service revision history | Earlier immutable revisions expand to show their saved date, amount/currency, purpose, and project reference when present; labels are localized AR/EN/FR. | NOT RUN |
| Rejected correction capability | On a rejected claim, show correction only when server `can_correct` is true; resubmit remains separately gated by `can_resubmit`. | NOT RUN (coverage in draft PR #623) |
| Self-service route boundary | UI requests use only company-scoped `/my-expense-claims` and `/my-expense-claim-choices` routes without employee/branch selectors. | NOT RUN |
| Create authorization | The new-claim action appears only when the server response grants `can_create_draft` and supplies `employee_version`. | NOT RUN |
| Create concurrency | Draft creation sends the employee version in `If-Match` and an operation ID; payload has no employee or branch selector. | NOT RUN |
| Claim mutation concurrency | Submit sends the selected claim version and operation ID over the self-service action route. | NOT RUN |
| Mutation client contract | Revision/correction/submit/resubmit/withdraw methods remain on own routes with version and operation headers. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
