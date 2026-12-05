# F43 travel policy branch refresh generation coverage

**Source dependency:** PR #573 at
`6be75e35d94267fa2f809b18a62af7f6499d7454` (base at the time: B010
`841931e12caab4bb143f4b1b77663e4da634ded0`).
Both controlled-response widget cases are **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Retry loading state | After a branch-directory failure, overlapping retries clear the visible error and show loading while responses are pending. | NOT RUN |
| Newest authorized scope wins | Resolve the newest retry with an authorized branch list before the older retry. | NOT RUN |
| Stale success ignored | Resolve the older request with a different scope/capability result; the latest exact-branch option remains. | NOT RUN |
| Stale error ignored | Reject the older request after the newer authorized result; the error view stays hidden and the authorized branch option remains. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
