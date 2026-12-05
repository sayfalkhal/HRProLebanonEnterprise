# F42 self-service expense-choice negative source matrix

**Source dependency and test base:** PR #575 at
`465166e7108987fec26d7269072ddf337ca23a07`, stacked on PR #574 at
`a41b9ac4a6ba06a5f4cf869d4fdc2f1ac18ed778`.
The source assertions are **NOT RUN**.

| Invariant | Source assertion | Status |
|---|---|---|
| Missing binding | No company-bound employee subject is denied. | NOT RUN |
| Employee state | Missing or archived employee rows are denied before reading choices. | NOT RUN |
| Client selectors | Only GET is accepted; employee/branch path selectors are absent and query selectors are rejected before data access. | NOT RUN |
| Exact-scope permission | Choice read requires submit and sensitive-read access at the employee-derived company/branch scope; permission denial fails closed. | NOT RUN |
| Response minimization | Choice response omits employee and branch identifiers. | NOT RUN |
| Manager route | Existing manager category/currency routes remain separately dispatched. | NOT RUN |

**Blocked invariant:** W6 identified that identity revocation or employee branch
transfer can race between reading the subject/branch and returning choices.
Coverage must be amended after W1 adds same-transaction locking and revalidation
of the active binding and employee branch; these assertions do not establish
race safety.

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
