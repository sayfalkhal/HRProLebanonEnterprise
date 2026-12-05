# F45 performance cycle backend source matrix

Scope: approved F45 cycle setup and assignment foundation in #232, continuation
checkpoint #232 comment 7438141402. All coverage is source-only and **NOT RUN**.
The request dispatcher remains a separate W4 integration responsibility.

| Requirement | Source coverage |
| --- | --- |
| List cycles for company scope or one exact branch | Request parser rejects unsupported/repeated query parameters; data query uses exact nullable `branch_id` scope and returns read/manage capabilities. |
| Read cycle details | Stored cycle branch is used to check exact-scope `employee.read_sensitive` and `employee.manage` before exposing employee/reviewer IDs, assignment snapshots, or events. |
| Create cycle | Exact fields are required, title/date inputs are bounded and validated, company scope uses `branch_id: null`, and creation starts in draft with actor-bound operation receipt/event. The title is encrypted at rest with company and stable cycle resource context; authorized list/detail reads decrypt it while preserving the public `title` DTO field. Operation receipts contain only an input digest and minimal ID/state/version response; audit events do not store the title. |
| Assign participant and reviewers | Requires expected version and operation ID; locks cycle then employee; participant must be active, same-company and in the current branch for branch cycles; assigned branch is snapshotted. Reviewer IDs must be unique active company members with manage and sensitive-read access at the exact cycle scope. The assigning actor and cycle creator are rejected as reviewers. |
| Draft/open/closed state | Only draft→open and open→closed transitions are exposed; mutation increments version under row lock. Opening requires participants. Every version has an append-only event, same-transaction receipt, and audit fact. |
| Database isolation | RLS scopes cycle/participant/event access. Trigger guards enforce actor, state, exact branch, reviewer permissions, receipt/event consistency, and immutable history. |
| Deferred review work | No review, decision, or self-assessment endpoint is included. This slice rejects the assigning actor and cycle creator as reviewers; it makes no employee-subject self-review prevention claim until #246 identity binding. |
| Execution status | Source test added; tests, build, analyze, format, check, codegen, and setup were **NOT RUN** by repository policy. |
