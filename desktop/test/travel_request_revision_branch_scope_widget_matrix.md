# F43 immutable revision branch-scope display

**Source base:** `batch/B010@56b0b4d5532c42db01812e7aee1afce0b64e81df`.
Widget/source cases are **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Branch snapshot preservation | The read client retains each revision's exact `branch_id`; a transfer amendment can show the earlier and later IDs independently. | NOT RUN |
| Localized authorized detail | AR/EN/FR manager detail labels each revision's stored value as “Recorded branch ID” and does not infer a current branch name. | NOT RUN |
| No list or self-service exposure | Both branch IDs are absent from the request list and appear only after opening the existing authorized manager detail. The detail request remains `/travel/requests/{id}` with no new query or route. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
