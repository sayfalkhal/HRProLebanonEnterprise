# F42 identity-bound self-service UI coverage

**Source dependency:** W2 PR #580 at
`deadc48cde206852e139d53fa93738e7f1c5b9cb` (based on locked choices PR #584).
All widget and source assertions are **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Locale coverage | AR/EN/FR localize all known claim statuses and draft actions/history event labels. | NOT RUN |
| Saved category unavailable | If a revision contains a category ID absent from the authorized choices, detail shows localized “Unavailable” without showing the raw ID. | NOT RUN |
| Self-service review-cycle history | Authorized detail shows localized cycle/step outcomes, reasons, and timestamps while omitting reviewer and actor IDs. | NOT RUN |
| Self-service revision history | Earlier immutable revisions expand to show their saved date, amount/currency, purpose, and project reference when present; labels are localized AR/EN/FR. | NOT RUN |
| Self-service route boundary | UI requests use only company-scoped `/my-expense-claims` and `/my-expense-claim-choices` routes without employee/branch selectors. | NOT RUN |
| Create authorization | The new-claim action appears only when the server response grants `can_create_draft` and supplies `employee_version`. | NOT RUN |
| Create concurrency | Draft creation sends the employee version in `If-Match` and an operation ID; payload has no employee or branch selector. | NOT RUN |
| Claim mutation concurrency | Submit sends the selected claim version and operation ID over the self-service action route. | NOT RUN |
| Mutation client contract | Revision/correction/submit/resubmit/withdraw methods remain on own routes with version and operation headers. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
