# F42 expense-claim limit exact-route source matrix

**Source dependency:** PR #560 at `e5d0d8043c0a487e0d79bdbb6975b4cc6e084e68`.
Base: `batch/B010@77f690399cbdacdd1d7e6f068ce60c079a7fd89f`.
Assertions are source-only and **NOT RUN**.

| Invariant | Source assertion | Status |
|---|---|---|
| Method restriction | Only POST requests are eligible for the transition allowlist. | NOT RUN |
| Exact route | The matcher is anchored to `/v1/companies/{company}/employees/{employee}/expense-claims/{claim}/{submit|resubmit}`. | NOT RUN |
| Valid submit | A canonical submit route matches. | NOT RUN |
| Valid resubmit | A canonical resubmit route matches. | NOT RUN |
| Invalid prefix | An unrelated prefix with the same `/expense-claims/{id}/submit` suffix does not match. | NOT RUN |
| Invalid resource path | A company route without the employee segment does not match. | NOT RUN |
| Invalid transition | A different claim action does not match. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
