# F42 submission and review lifecycle source matrix

**Contract:** owner-approved F42 lifecycle in Issue #220, including the exact
submission/review/resubmission/correction rules frozen for the stage-2 slice.
These source assertions are **NOT RUN** and do not claim functional acceptance.
The matrix is separate from W5 #516's desktop workflow/widget files.

| Area | Source assertions | Status / boundary |
|---|---|---|
| Review request validation | Exact `{decision,reason}` body; only `approve` / `reject`; reject requires a trimmed nonempty reason up to 2,000 runes; approve requires `reason:null`; parser validation precedes data mutation. | `expense_claim_request.dart`; NOT RUN. |
| Submit/resubmit eligibility | Submit accepts only `draft`; resubmit accepts only `rejected`; both require the expected version before cycle creation, state update, event, or audit. | `expense_claim_workflow.dart`; failure is a conflict inside the transactional idempotent mutation; NOT RUN. |
| Review eligibility and replay identity | Review accepts only `submitted` at current version, selects the first undecided step, and rejects missing/wrong actor before decision insert. Canonical operation input includes decision and reason. | `expense_claim_workflow.dart`; shared `operations.apply` receipt/replay path is source-pinned; NOT RUN. |
| Self-review and policy snapshot | Opening a cycle only for draft/rejected claim state, rejects submitter if in reviewer list, snapshots current policy/version and creates ordered steps from configured reviewers. | Migration 120; no reviewer skipping/defaults; NOT RUN. |
| Database decision authorization | Decisions are insert-only; database trigger validates the current pending cycle, first undecided step, actor assignment, actor/operation identity, and submitter exclusion. | Migration 120; protects direct SQL writes in addition to API route checks; NOT RUN. |
| Completion/rejection guard | Pending cycle may transition once to approved/rejected; rejection requires a matching reject decision by the current actor/operation; approval requires every step approved and the final decision by the last reviewer. | Migration 120; NOT RUN. |
| Correction lifecycle | Correction accepts approved/rejected only at current version, encrypts purpose, appends next immutable revision, returns claim to draft, and emits a distinct corrected event. Resubmission is a separate operation. | Stage-2 contract; no in-place editing of submitted revision or silent auto-submit; NOT RUN. |
| No-mutation and transaction boundary | All claim mutations pass through `operations.apply`, claim `FOR UPDATE`, version comparison and one transaction. Invalid state/version/reviewer guards precede lifecycle inserts/updates. | Source ordering assertions; rollback semantics are not exercised because tests are NOT RUN. |

## Existing coverage review

- Existing F42 integration source covers a successful one-reviewer approval,
  scoped reviewer detail, and configuration-deactivation races; it does not
  currently pin the rejection parser, wrong-stage reviewer rejection,
  correction status eligibility, or DB rejection/approval transition guards.
- Existing `f42_claim_limits_source_test.dart` covers snapshot timing,
  idempotency/versioning, and limit locking; this file does not edit it.
- W5 #516 owns desktop workflow and widget paths; this source-only addition
  edits a new backend test and matrix file only.
- Tests, checks, build, analyze, format, and setup: **NOT RUN**.
- Functional acceptance: **NOT CLAIMED**.
