# F49 identity binding source regression matrix

Baseline: draft PR #454, security-fix commit `a5ada0e8f7160567bbafff4457b2a6084f1bd399`.
Coverage file: `employee_identity_bindings_source_test.dart`.
Execution status: **NOT RUN**. Owner authorization for tests remains required.

| Frozen behavior | Source evidence asserted | Status |
| --- | --- | --- |
| Company-scoped list, create, and revoke routes only | Route regexes, method guards, no query parameters, API dispatch | NOT RUN |
| `company.manage` authorization | List access check and idempotent create/revoke permission | NOT RUN |
| Exact request bodies and password reauthentication | Create/revoke allowlists, size limit, reauth occurs before data mutation/replay | NOT RUN |
| Password exclusion from receipts and persistence | Canonical operation input contains only identity/version fields; data layer has no password field | NOT RUN |
| Existing company member plus active, non-archived employee | Same-company joins and eligibility predicates before insert | NOT RUN |
| One active binding per company/user and per company/employee | Partial unique indexes on active rows | NOT RUN |
| Create/revoke optimistic version and idempotency | Operation ID, expected version, canonical identity fields, replay status, state/version checks; revoke delegates to a scoped SECURITY DEFINER function | NOT RUN |
| Server-derived employee subject | Resolver filters by `hr.actor_id()`, company, active binding, active employee, and enabled account | NOT RUN |
| Disable/termination/archive revocation | Lifecycle triggers revoke bindings; account disable also revokes sessions | NOT RUN |
| Immutable audited lifecycle history | Per-version uniqueness, event/audit triggers, fixed identity columns, one-way status transition, current-state checks for system revocation reasons | NOT RUN |
| Database access boundary | RLS policies; runtime and dev roles receive SELECT/INSERT only, UPDATE/DELETE and event DML are revoked; scoped functions are executable by those roles | NOT RUN |

