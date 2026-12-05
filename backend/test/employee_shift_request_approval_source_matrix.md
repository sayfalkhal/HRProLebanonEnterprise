# F25 approval queue and atomic apply source cases

Status: **source assertions drafted against W1 #483 @ `c31049a`; NOT RUN**. The assertion file is `employee_shift_request_approval_source_test.dart`.

| Case | Required source evidence after W1 handoff | State |
| --- | --- | --- |
| Branch-scoped queue | Queue selects only the actor's current assigned reviewer step; it requires current `employee.manage` and `employee.read_sensitive` for that step's branch, without requiring cross-branch permissions. | Covered in source; NOT RUN |
| Globally ordered stage decision | Requester/peer branches have deterministic global order by `branch_order`, then `step`; queue exposes only the globally next reviewer, and decision rejects any later branch or step until every earlier stage is approved. | Covered in source; NOT RUN |
| Decision idempotency/version | Operation receipt binds the complete decision input; request and decision versions are checked under transaction/lock; replay with changed input or stale version conflicts without writes. | Covered in source; NOT RUN |
| Successful replay after a stage is complete | A retry with the same operation ID returns the stored response after the decision has been recorded; scope is re-authorized from the original receipt or equivalent, rather than requiring a still-pending decision row. Reusing that operation ID with changed input conflicts. | Covered in source; NOT RUN |
| Rejection reason | Rejection requires a non-empty bounded reason at parser and database/transition boundary; approvals may omit it. | Covered in source; NOT RUN |
| Self-approval exclusion | Actor-derived employee subject cannot approve a request where they are requester or swap peer, even if the actor has reviewer permission. | Covered in source; NOT RUN |
| Cross-branch approval | Each configured stage is authorized only against that stage's branch; no single actor needs or receives authority across both branches. Both branches' ordered stages must complete. | Covered in source; NOT RUN |
| Fail-closed policy | Missing, inactive, empty, or stale branch policy/snapshot cannot advance the request or mutate a schedule. | Covered in source; NOT RUN |
| Atomic final apply | Only the globally last approval invokes the apply path. It verifies snapshots/versions, reviewer scope, peer consent, employee state/version/branch, date openness, and schedule conflicts in one transaction before either schedule changes. The service decrypts the approved self-change payload and passes it to the schedule writer; swap schedules are exchanged. | Covered in source; NOT RUN |
| Database completion proof | The request cannot transition to `approved` until transaction-bound evidence proves each expected participant has an employee update, schedule insert, and matching history insert for the request's date/kind/actor. The context is consumed after status approval; a deferred trigger rejects leaked context. The DB evidence records participant/date/kind/actor completion and does **not** independently reconstruct or compare the encrypted approved schedule payload; payload selection is enforced by the transaction service. | Covered in source; NOT RUN |
| NULL override kind | The database apply schedule guard explicitly rejects NULL `override_kind`; SQL `NOT IN` alone is insufficient for NULL. | Covered in source; NOT RUN |
| Opposite-branch identifiers | A reviewer assigned only to one branch receives employee numbers only for branches where they have `employee.read_sensitive`; opposite-branch numbers are returned as null. | Covered in source; NOT RUN |
| Rollback and audit | Source pins one transaction for all writes and audit/event recording; item triggers prove the employee, schedule, and history rows all belong to the same apply before approval. | Covered in source; NOT RUN |
| Privilege boundary | Apply uses transaction-bound internal context, `SECURITY DEFINER` functions with pinned `search_path`, `PUBLIC` revokes, and explicit runtime grants; triggers constrain the allowed schedule and employee rows. | Covered in source; NOT RUN |
| Private evidence table | Runtime and development roles have no direct privileges on the apply-context or apply-item evidence tables; only narrow internal functions and triggers manipulate the evidence. | Covered in source; NOT RUN |
| Execution | Tests/checks/build/analyze/format remain prohibited until owner authorization. | NOT RUN |

Owner contract reference: #458 comment `7441561533` (manager resolution for cross-branch authority), plus accepted policy/approval contract comment `7441232874`.
