# F42 self-service expense-choice negative source matrix

**Source dependencies:** identity-scope helper PR #579 at
`0140fb78ea6a9719707f8e936cf134e992247338`, self-claim call sites PR #583 at
`5367bec25d0421bcbc715e826d49c25aab56ba47`, and locked self-choice route PR #584 at
`97b4f05e9a4843d68894f2c3ec7426943d5ab950` (stacked on #583).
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
