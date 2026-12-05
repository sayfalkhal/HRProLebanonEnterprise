# F43 travel policy branch refresh generation coverage

**Source dependency:** PR #573 at
`9662b18419d62981dcb68743a08cf5a0845b3d55` (base: B010
`2ea6b074edf7e33719bfc0389a3a598027baff78`).
Both controlled-response widget cases are **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Retry loading state | After a branch-directory failure, overlapping retries clear the visible error and show loading while responses are pending. | NOT RUN |
| Newest authorized scope wins | Resolve the newest retry with an authorized branch list before the older retry. | NOT RUN |
| Stale success ignored | Resolve the older request with a different scope/capability result; the latest exact-branch option remains. | NOT RUN |
| Stale error ignored | Reject the older request after the newer authorized result; the error view stays hidden and the authorized branch option remains. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
