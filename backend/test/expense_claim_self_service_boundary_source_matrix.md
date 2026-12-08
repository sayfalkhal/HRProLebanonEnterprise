# F42 self-service expense-claim boundary source matrix

**Source dependency and test base:** PR #574 at
`a41b9ac4a6ba06a5f4cf869d4fdc2f1ac18ed778` (based on
`batch/B010@d764309d7c9f0ba949780bdfe8c0c3933d2426b9`).
Assertions are source-only and **NOT RUN**.

| Invariant | Source assertion | Status |
|---|---|---|
| Authentication | Missing session actor receives 401 before self-route dispatch. | NOT RUN |
| Client selector input | Self route has no employee/branch selector; query selectors are rejected before identity resolution. | NOT RUN |
| Bound subject | Missing or mismatched company-bound employee identity is denied. | NOT RUN |
| Active employee scope | Archived or missing employee rows are denied; the branch is derived from the bound employee. | NOT RUN |
| Permission denial | Self-choice reads require submit and sensitive-read permission at the derived exact scope; denial fails closed. | NOT RUN |
| Mutation contracts | Create/revise/correct use the existing revision parser; submit/resubmit require an empty object; withdrawal rejects a body; versions and operation IDs remain required. | NOT RUN |
| Manager compatibility | The explicit employee-scoped manager route and its dispatch remain available. | NOT RUN |

**Blocked invariant:** W6 identified a race where identity revocation or branch
transfer may commit between binding/branch resolution and a later self-service
operation. Coverage must be amended after W1 adds same-transaction locking and
revalidation of the active binding and employee branch; these assertions do not
establish race safety.

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
