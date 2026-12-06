# F43 stored-scope sensitive authorization source matrix

Source-only regression coverage for the F43 stored-request-scope authorization
fix in #429 / migration123. Current B010 source base:
`a68714acbb4aa3fb3d30e72ecbf25bdcfee47c57`. All data is synthetic and
**NOT RUN**; no functional acceptance is claimed.

| Surface | Source case | Expected behavior |
|---|---|---|
| Review queue after transfer | Employee is transferred from branch A to branch B while a branch A request is pending. Actor has `travel.review` at A and `employee.read_sensitive` only at B. | GET review queue for A is generic 403 and reveals no request, employee, destination, or business purpose. |
| Detail after transfer | Same split-scope actor requests detail for the pending branch A trip. | Generic 403 with no request/revision/approval data. A second actor with `travel.read` and `employee.read_sensitive` both at stored branch A can read the same request. |
| Decision and event append | Split-scope actor attempts the assigned current decision using the current version. | Generic 403 and unchanged request version, decisions, events, audit facts, and operation receipt. A stored-scope reviewer completes the configured two-reviewer sequence: the first decision emits `approval_approved` and remains pending; the second emits `request_approved` and returns status `approved`, with each fact bound to its reviewer and operation ID. |
| Create after transfer | `travel_request_create_branch_source_test.dart` pins `createRequest` to `hr.lock_authorized_employee(..., ['employee.read_sensitive'])`, requires exact equality between the locked current branch and payload `branch_id`, rejects an empty/mismatched employee scope with `OperationDenied` before the mutation/INSERT callback, and checks the actor's sensitive-scope gate plus wrapper permissions. | A stale branch produces the existing generic 403 path before request/revision/event/audit writes; an equal current branch proceeds through scope resolution to the existing draft insert path. Source assertions remain **NOT RUN**; no runtime result is claimed. |
| Cleanup | Synthetic policy updates, requests, revisions, steps, decisions, events, sessions, actors, and roles are removed through owner-only cleanup. | Append-only triggers are disabled only under the existing cleanup savepoint and restored on success or rollback. |

## Source assertions added for manager stored-scope access

`travel_request_stored_scope_source_test.dart` pins the approved manager read and
mutation gates using `branch_id` stored on the request: the review queue checks
both permissions before querying, detail authorizes before child reads, the
versioned decision wrapper resolves its stored branch before its write callback,
and RLS binds request read/update plus revision, approval-step, decision, and
event appends to the same stored branch. It does not add a self-service or
branch-choice route or cover #404 historic claim links. These assertions are
**NOT RUN**.

No source tests, checks, builds, analysis, formatting, code generation, or setup
commands were run.
