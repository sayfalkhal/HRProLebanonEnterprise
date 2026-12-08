# F42 identity-bound self-service UI coverage

**Source dependencies:** W2 PR #580 at
`deadc48cde206852e139d53fa93738e7f1c5b9cb` (based on locked choices PR #584),
and W2 PR #614 at `7c7b9f10dd39dc41d7fbdd57344a7efbd895f150` (merged into B010
at `4f7d0d8cd0342f9d9fed2c435649dced4afba53b`), and W2 PR #620 at
`736495a9b29a786132427debd981574ef9cbc922` (merged into B010 at
`1f91845d57a15fcdc2869737ea149aa639496c7d`), and PR #622 at
`48e58b945445f0f19d64d2fea151cd24687f57af` (merged into B010 at
`8740495982241798303715f6b4f00ab692d4b1c1`), and PR #623 at
`8873c7b3e4a9a66254325eeb0555be29f05f12e1` (merged into B010 at
`c7d6143c7f1570c69388185a5027bb40da46a4f7`) for rejected-correction
capability coverage, and W2 PR #631 at
`e5f629dc964a0d6a49aee01401392f04a23561a3` (merged into B010 at
`45a5ef3507a9b91742a89a97714be013dc9cfdbc`) for prior-revision categories,
and W2 PR #636 at `ab82f71249cdf59a006d17c4641f6f1107872f4e` (merged into B010
at `07d858b516de69a8d03c2cb02aee78d9ba4f1adb`) for current revision timestamps,
and W2 PR #637 at `503adeb22d1489b04b0392400374a2f2c328a943` (merged into B010
at `191d9659cc7a446d90f10a8ed3b8d12b385ef2da`) for stale detail invalidation.
Current audit base:
`batch/B010@04cbb3b379d408a64570ef82c3458a57016328c3`. All widget and source
assertions are **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Locale coverage | AR/EN/FR localize all known claim statuses and draft actions/history event labels. | NOT RUN |
| Rejected correction capability | On a rejected claim, show correction only when server `can_correct` is true; preserve resubmit visibility solely from `can_resubmit`. | NOT RUN |
| Saved category unavailable | If a revision contains a category ID absent from the authorized choices, detail shows localized “Unavailable” without showing the raw ID. | NOT RUN |
| Self-service review-cycle history | AR/EN/FR localize cycle/step outcomes and reason/time labels; free-text reasons remain verbatim, timestamps remain ISO-UTC, null decisions show pending, and reviewer/actor IDs stay hidden for decided and pending steps. | NOT RUN |
| Current revision timestamp | AR/EN/FR display the current immutable revision's localized `created_at` label and preserve its ISO-UTC timestamp. | NOT RUN |
| Self-service history record version | AR/EN/FR display each event's own `version` alongside its event and timestamp; fixture distinguishes claim version 8 from history event version 7. | NOT RUN |
| Self-service list last updated | AR/EN/FR summaries show the localized last-updated date when `updated_at` differs from `created_at`. | NOT RUN |
| No category value | `my_expense_claims_category_fallback_source_test.dart` pins null/empty category IDs to the em dash placeholder and nonempty unavailable IDs to localized “Unavailable”. | NOT RUN |
| Self-service revision history | Earlier immutable revisions expand to show saved date, amount/currency, category, purpose, and project reference when present. Category labels use authorized localized choices; a no-longer-available category stays generic and never exposes its ID. Labels are localized AR/EN/FR. | NOT RUN |
| Self-service cost-center reference | Current and earlier revisions with a stored cost-center reference show a localized presence label in AR/EN/FR while suppressing the opaque identifier. | NOT RUN |
| Self-service route boundary | UI requests use only company-scoped `/my-expense-claims` and `/my-expense-claim-choices` routes without employee/branch selectors. | NOT RUN |
| Create authorization | The new-claim action appears only when the server response grants `can_create_draft` and supplies `employee_version`. | NOT RUN |
| Create concurrency | Draft creation sends the employee version in `If-Match` and an operation ID; payload has no employee or branch selector. | NOT RUN |
| Claim mutation concurrency | Submit sends the selected claim version and operation ID over the self-service action route. | NOT RUN |
| Mutation client contract | Revision/correction/submit/resubmit/withdraw methods remain on own routes with version and operation headers. | NOT RUN |
| Stale detail response | If a refreshed list removes the selected claim while its detail request is pending, a late success cannot repopulate the detail pane or trigger choices; a late error cannot show a stale error banner. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
