# F43 stored-scope sensitive authorization source matrix

Source-only regression coverage for the F43 stored-request-scope authorization
fix in #429 / migration123. All data is synthetic and **NOT RUN**; no functional
acceptance is claimed.

| Surface | Source case | Expected behavior |
|---|---|---|
| Review queue after transfer | Employee is transferred from branch A to branch B while a branch A request is pending. Actor has `travel.review` at A and `employee.read_sensitive` only at B. | GET review queue for A is generic 403 and reveals no request, employee, destination, or business purpose. |
| Detail after transfer | Same split-scope actor requests detail for the pending branch A trip. | Generic 403 with no request/revision/approval data. A second actor with `travel.read` and `employee.read_sensitive` both at stored branch A can read the same request. |
| Decision and event append | Split-scope actor attempts the assigned current decision using the current version. | Generic 403 and unchanged request version, decisions, events, audit facts, and operation receipt. A stored-scope reviewer completes the configured two-reviewer sequence: the first decision emits `approval_approved` and remains pending; the second emits `request_approved` and returns status `approved`, with each fact bound to its reviewer and operation ID. |
| Create after transfer | Company manager creates a request for the transferred employee with stale branch A, then with current branch B. | Stale branch A request is generic 403 with no request/revision/event/audit/receipt change; current branch B draft succeeds and records the matching branch. |
| Cleanup | Synthetic policy updates, requests, revisions, steps, decisions, events, sessions, actors, and roles are removed through owner-only cleanup. | Append-only triggers are disabled only under the existing cleanup savepoint and restored on success or rollback. |

No source tests, checks, builds, analysis, formatting, code generation, or setup
commands were run.
