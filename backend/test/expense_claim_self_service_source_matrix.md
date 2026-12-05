# F42 identity-bound self-service API source matrix

**Source dependency:** locked identity helper PR #579 (`hr.lock_employee_identity_scope(company)`).
**Contract:** owner approval #220 and employee binding #246 / migration 126.
Coverage is source-only and **NOT RUN**.

| Invariant | Source assertion | Status |
|---|---|---|
| No client identity | The `/my-expense-claims` route accepts company and claim IDs only; it has no employee or branch path/query input. | NOT RUN |
| Binding-derived subject | The handler derives employee through the locked identity-scope helper; data methods call it inside reads and mutations. | NOT RUN |
| Active branch permission | Self reads and mutations lock/revalidate employee and binding in the same transaction; returned current branch scopes existing submit/read/sensitive-read permissions. | NOT RUN |
| Create draft version token | Self GET list adds the locked `employee_version` needed by the existing create `If-Match`; it adds no `employee_id` or current `branch_id`. Manager list response is unchanged. | NOT RUN |
| Read scope | Self list/detail and review-history reads lock the bound subject; review history also repeats current scoped read/submit/review plus sensitive-read authorization in its own transaction. | NOT RUN |
| Response minimization | Self list/detail/history omit branch, submitter, creator, reviewer, actor, policy, and job-title identifiers; a private creator bit is removed by the route before serialization. Manager response fields remain unchanged. | NOT RUN |
| Draft payload parity | Self draft create/revision/correction delegates to existing exact revision parser; no receipt, employee, branch, or submitter fields are added. | NOT RUN |
| Mutation parity | Submit/resubmit use exact empty-object bodies; withdraw uses the existing bodyless contract; all mutations retain If-Match and x-operation-id. | NOT RUN |
| Self actions | The self route supports list, detail, create, revise, withdraw, submit, resubmit, and correction; it does not expose review. | NOT RUN |
| Manager route isolation | Existing `/employees/{employee}/expense-claims` route and authorization flow remain available without self-service changes. | NOT RUN |

No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
