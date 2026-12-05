# F46 training type and session snapshot source cases

Status: **case plan prepared; W1 implementation/source handoff pending; NOT RUN**. Add source assertions only after reviewing the exact committed W1 head. The owner-approved contract is #490, based on the B010 head current when that issue was opened.

| Case | Required source evidence after W1 handoff | State |
| --- | --- | --- |
| Course type constraint | Additive migration129 allows only `internal`, `external`, or `other`; legacy null course types remain representable and no backfill/inference is introduced. | Pending implementation |
| Explicit new-course type | Course creation API requires caller-provided `training_type` from `internal|external|other`; data insert persists it and response/list DTO returns it. | Pending implementation |
| One-time legacy set-type action | `PATCH /v1/companies/{company}/training/courses/{id}/type` accepts exactly `{training_type}` with If-Match and operation ID; dedicated action accepts only legacy null, requires current course version, and is idempotent. It cannot alter a non-null type. | Pending implementation |
| No set-type after use | One-time type assignment fails closed if any session, result, or other frozen use exists. | Pending implementation |
| Authorization and scope | Course type creation/backfill retains `training.manage` and exact company/branch scope; no broad course PATCH or extra permission is added. Course list exposes `can_set_type` only when the actor has `training.manage`, type is null, and no session/result exists. | Pending implementation |
| Session creation snapshot | New session requires a configured course. DB derives/validates session snapshot equals the selected course type; client input cannot choose or override the snapshot. Session request contract does not accept a client-supplied type. | Pending implementation |
| Legacy null snapshots | Existing session snapshots remain null; migration does not infer/backfill history. | Pending implementation |
| Draft-only reassignment | Reassigning the course refreshes snapshot only for a `draft` session with no registrations or results. DB guard validates the exact target course and type; all other cases fail closed. | Pending implementation |
| Version, operation, event | Existing If-Match/version and operation receipt behavior remains enforced; successful course/session writes append expected history/event rows. | Pending implementation |
| DTO propagation | Course and session response/list DTOs expose `training_type` and snapshot fields without leaking client-controlled values. | Pending implementation |
| Migration compatibility | Migration129 is additive; migration117 remains unchanged; no legacy history links, duration math, or timezone calculations are introduced. | Pending implementation |
| Execution | Tests/checks/build/analyze/format remain prohibited until owner authorization. | NOT RUN |

W1 confirmed the route and request shape above; source assertions will still be bound to the exact immutable implementation head before review. This branch contains a coverage plan only until that handoff.
