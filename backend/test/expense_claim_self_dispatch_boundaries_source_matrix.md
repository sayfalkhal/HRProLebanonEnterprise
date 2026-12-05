# F42 self-service dispatch boundary source matrix

**Source dependency:** current B010 `73f1edf9c312bf3023347e198268c6ebaefb66e7`, including the locked identity helper (#579) and self-claim call sites (#583). Assertions target `ExpenseClaimRequest.handle` and `_handleMine`; they do not reference the retired identity resolver.

Coverage is source-only and **NOT RUN**.

| Invariant | Required source evidence | Status |
|---|---|---|
| Missing or invalid session | `handle` returns 401 and exits before dispatching `/my-expense-claims` to `_handleMine`. | NOT RUN |
| Query selector rejection | `_handleMine` rejects any query parameters with the existing invalid-claim response path before resolving the session-bound subject or reading claim data. | NOT RUN |

These cases complement the merged #583/#578/#584 identity, mutation, and choice-scope coverage. No application code is changed.

No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
