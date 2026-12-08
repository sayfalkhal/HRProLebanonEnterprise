# F44 active employee goal target, owner, and participant source matrix

**Source dependency:** W1 PR #602 implementation head `ad180e341126f87bf33f7be0b4dce92ec06703bd` was originally based on B010@`6de9894b94773175b31c64e68f4825593d04df42`; current integrated B010 is `45a5ef3507a9b91742a89a97714be013dc9cfdbc`. Migration136 is additive; migration119 remains unchanged. Assertions are source-only and **NOT RUN**.

| Invariant | Required source evidence | Status |
|---|---|---|
| Active same-company control | Shared employee scope matches exact company and employee IDs, requires `status='active'` and `archived_at IS NULL`, and preserves existing permission checks. Active employees remain eligible. | NOT RUN |
| Suspended/terminated target rejection | The employee-scope helper and additive direct goal-target guard admit only the active status; suspended and terminated are excluded. | NOT RUN |
| Revision owner rejection | API create preflight uses the active employee helper; revision inserts from API and direct SQL pass through an additive owner guard that requires the exact active same-company employee. | NOT RUN |
| Participant rejection | API create preflight uses the active employee helper; participant inserts from API and direct SQL pass through an additive participant guard that requires the exact active same-company employee. | NOT RUN |
| Lock order and employee-state serialization | Target guard locks the exact employee row `FOR SHARE`; owner and participant guards lock the goal row first with `FOR UPDATE`, then the exact employee row `FOR SHARE`. These employee row locks serialize the inserts with status-changing updates. | NOT RUN |
| Existing behavior | Existing migration119 authorization, target/owner consistency, RLS, and append-only guards remain present. | NOT RUN |

No test, check, build, analysis, formatting, setup, or runtime commands were run.
