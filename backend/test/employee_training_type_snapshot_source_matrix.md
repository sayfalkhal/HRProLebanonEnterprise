# F46 training type and session snapshot source cases

Status: **source assertions authored against W1 #494@8e37bb87420b136b8f25c57951f8d2b018027387; NOT RUN**. This source-only PR targets current B010 and depends on #494 being merged before these assertions can be run. The owner-approved contract is #490.

| Case | Required source evidence after W1 handoff | State |
| --- | --- | --- |
| Course type constraint | Additive migration129 allows only `internal`, `external`, or `other`; legacy null course types remain representable and no backfill/inference is introduced. | Covered in source assertions |
| Explicit new-course type | Course creation API requires caller-provided `training_type` from `internal|external|other`; data insert persists it and response/list DTO returns it. | Covered in source assertions |
| One-time legacy set-type action | `PATCH /v1/companies/{company}/training/courses/{id}/type` accepts exactly `{training_type}` with If-Match and operation ID; dedicated action accepts only legacy null, requires current course version, and is idempotent. It cannot alter a non-null type. | Covered in source assertions |
| No set-type after use | One-time type assignment fails closed if any session or result exists. | Covered in source assertions |
| Authorization and scope | Course type creation/backfill retains `training.manage` and company scope. Course list exposes `can_set_type` only when the actor has `training.manage`, type is null, and no session/result exists. | Covered in source assertions |
| Session creation snapshot | New session requires a configured course. DB derives session snapshot from the exact company/course row; client input cannot choose or override it. | Covered in source assertions |
| Legacy null snapshots | Existing session snapshots remain null; migration does not infer/backfill history. | Covered in source assertions |
| Draft-only reassignment | Reassigning the course refreshes snapshot only for a `draft` session with no registrations or results. DB guard validates the exact target course and type; all other cases fail closed. | Covered in source assertions |
| Version, operation, event | Type assignment uses the expected version and operation ID; database guard requires same-version `course_changed` event by the actor and a completed `training.manage` receipt. | Covered in source assertions |
| DTO propagation | Course and session response/list DTOs expose training type; the session request field allowlist excludes client-supplied type. | Covered in source assertions |
| Migration compatibility | Migration129 is additive; migration117 remains unchanged; no duration or timezone fields/calculations are introduced. | Covered in source assertions |
| Execution | Tests/checks/build/analyze/format remain prohibited until owner authorization. | NOT RUN |

W1 confirmed the route and request shape. Assertions are bound to the exact immutable source head above. No test, check, build, analysis, or formatting command has been run; execution remains NOT RUN pending owner authorization.
