# F42 self-service expense-choice negative source matrix

**Source dependencies:** identity-scope helper PR #579 at
`0140fb78ea6a9719707f8e936cf134e992247338`, self-claim call sites PR #583 at
`399b6c4d0db4df97822322e411b9919dbd4abe83`, and locked self-choice route PR #584 at
`fe96e62b3ca8ee1deeec1fb9131ae3bbc8f61e81` (stacked on #583).
The source assertions are **NOT RUN**.

| Invariant | Source assertion | Status |
|---|---|---|
| Missing binding | No company-bound employee subject is denied. | NOT RUN |
| Binding lifecycle | Disabled accounts, revoked/replaced bindings, or a binding that changes during helper lock/revalidation fail closed. | NOT RUN |
| Employee state | Missing, inactive/terminated, or archived employee rows are denied before reading choices. | NOT RUN |
| Same-transaction scope | The choices transaction locks and revalidates identity scope before permissions or category/currency reads. | NOT RUN |
| Client selectors | Only GET is accepted; employee/branch path selectors are absent and query selectors are rejected before data access. | NOT RUN |
| Exact-scope permission | Choice read requires submit and sensitive-read access at the employee-derived company/branch scope; permission denial fails closed. | NOT RUN |
| Choice filtering | Only active categories/currencies at the locked current branch are returned; inactive and other-branch rows are excluded. | NOT RUN |
| Response minimization | Choice response omits employee and branch identifiers. | NOT RUN |
| Manager route | Existing manager category/currency routes remain separately dispatched. | NOT RUN |

All assertions remain source-only and target the helper and call sites pinned above.
They do not claim runtime behavior or test execution.

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
