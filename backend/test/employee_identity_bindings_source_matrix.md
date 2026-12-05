# F49 identity binding source regression matrix

Baseline: draft PR #454, commit `ec5e650e7507a707cbcaf2812a8a52e4eb2c0f06`.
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
| Create/revoke optimistic version and idempotency | Operation ID, expected version, canonical identity fields, replay status, state/version checks | NOT RUN |
| Server-derived employee subject | Resolver filters by `hr.actor_id()`, company, active binding, active employee, and enabled account | NOT RUN |
| Disable/termination/archive revocation | Lifecycle triggers revoke bindings; account disable also revokes sessions | NOT RUN |
| Immutable audited lifecycle history | Per-version uniqueness, event/audit triggers, fixed identity columns, one-way status transition | NOT RUN |
| Database access boundary | RLS policies, scoped runtime grants, public function revokes | NOT RUN |

