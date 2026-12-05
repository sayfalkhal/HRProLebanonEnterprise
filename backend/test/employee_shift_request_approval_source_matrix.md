# F25 approval queue and atomic apply source cases

Status: **case plan prepared; implementation/source review pending W1; NOT RUN**.
This file is a source-coverage checklist, not evidence that the paths already
exist. Add assertions only after reviewing W1's exact pushed source.

| Case | Required source evidence after W1 handoff | State |
| --- | --- | --- |
| Branch-local review queue | Queue selects only the actor's current assigned reviewer steps in the requested company/branch scope; it requires current `employee.manage` and `employee.read_sensitive`; no broad cross-branch authority. | Pending implementation |
| Ordered stage decision | A decision must match the request's immutable policy snapshot, policy version, branch order, current step, and assigned reviewer; a later step cannot skip an earlier pending stage. | Pending implementation |
| Decision idempotency/version | Operation receipt binds the complete decision input; request and decision versions are checked under transaction/lock; replay with changed input or stale version conflicts without writes. | Pending implementation |
| Successful replay after a stage is complete | A retry with the same operation ID returns the stored response after the decision has been recorded; scope is re-authorized from the original receipt or equivalent, rather than requiring a still-pending decision row. Reusing that operation ID with changed input conflicts. | Pending implementation |
| Rejection reason | Rejection requires a non-empty bounded reason at parser and database/transition boundary; approvals may omit it. | Pending implementation |
| Self-approval exclusion | Actor-derived employee subject cannot approve a request where it is requester or swap peer, even if the actor has reviewer permission. | Pending implementation |
| Cross-branch approval | Each configured stage is authorized only against that stage's branch; no single actor needs or receives authority across both branches. Both branches' ordered stages must complete. | Pending implementation |
| Fail-closed policy | Missing, inactive, empty, or stale branch policy/snapshot cannot advance the request or mutate a schedule. | Pending implementation |
| Atomic final apply | Only the last required branch-local approval can invoke one transaction/function. It verifies snapshot/version, all reviewer scoped authorities and decisions, peer consent, employee active/archive/version/branch state, effective date/open period, and schedule conflicts before either schedule changes. | Pending implementation |
| Rollback and audit | Any validation/write failure leaves both schedules unchanged; successful atomic apply creates the expected history/audit/event records once. | Pending implementation |
| Privilege boundary | If apply uses a database function, it is narrowly scoped, `SECURITY DEFINER` with pinned `search_path`, revoked from `PUBLIC`, granted only to needed runtime roles, and validates invariants internally. | Pending implementation |
| Execution | Tests/checks/build/analyze/format remain prohibited until owner authorization. | NOT RUN |

Owner contract reference: #458 comment `7441561533` (manager resolution for
cross-branch authority), plus the accepted policy/approval contract in comment
`7441232874`.
