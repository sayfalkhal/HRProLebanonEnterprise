# F46 registration read snapshot source matrix

Source-only coverage for the company/session registration list. Tests and checks are **NOT RUN**.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| Stable parent scope | `TrainingRegistrations.list` locks the exact company/session row `FOR SHARE` before reading registrations and computing capabilities. | NOT RUN |
| Branch move serialization | Source coverage pins `TrainingSessions.update` locking the same company/session row `FOR UPDATE` before its branch-changing update, so the roster response cannot combine registration RLS evaluated under a new branch with capabilities computed from the previously read branch. | NOT RUN |
| Tenant/session filter | The roster query remains constrained to the exact company and session. | NOT RUN |
| Existing result-read pattern | `TrainingResults.list` uses `_sessionScope`, which locks the session `FOR SHARE` before permission checks and result reads. | NOT RUN |
| Authorization and payload | No permission or RLS rule, response field, or report semantics are changed. | NOT RUN |
| Execution gate | Tests/checks/build/analyze/format/runtime remain unrun. | NOT RUN |

Aggregate training reports, report population, and hour calculation remain governed by owner decision thread #457; this change does not implement or infer them.
