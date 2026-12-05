# F43 travel request detail snapshot source matrix

**Source dependency and test base:** PR #568 at
`160060749e12801bbf89a93b5a73c949081aea83` (based on
`batch/B010@77f690399cbdacdd1d7e6f068ce60c079a7fd89f`).
Assertions are source-only and **NOT RUN**.

| Invariant | Source assertion | Status |
|---|---|---|
| Parent row lock | `getRequest`'s request SELECT includes `FOR SHARE` in that query. | NOT RUN |
| Lock ordering | The parent row lock precedes revision, approval-step, and event reads. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
