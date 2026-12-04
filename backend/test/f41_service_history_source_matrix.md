# F41 service-history source regression matrix

**Status:** planning matrix for W1's schema and API contract. The owner approved
the service-history and provenance foundation under #216, but no legal
eligibility formula, rate, wage basis, rounding rule, or settlement amount may
be inferred. Add executable source cases only after W1 confirms exact routes,
fields, event names, and authorization behavior. Tests remain NOT RUN.

Every fixture must be synthetic and state effective dates, event ordering,
actors, and provenance explicitly. A recorded timestamp (`occurred_at`) is not a
service-effective date. Existing hire dates, employee status events, contract
dates, compensation history, or payroll output must not be backfilled or
reinterpreted as an authoritative service interval.

## Service interval and event contract

| Area | Source cases after contract lands | Required invariant | Test layer |
| --- | --- | --- | --- |
| Service start | Explicit initial start date, recorded-at time different from effective date, and a later start after a service gap | Persist and return the caller-supplied effective date separately from recorded time and source; never derive it from hire date or `occurred_at` | API/DB |
| Service end | Explicit end date and termination reason; end before start; missing required reason/date | Valid event preserves explicit end date and reason provenance; invalid or incomplete event is rejected before service/audit/receipt writes | API/DB |
| Rehire | End then explicit rehire start after a gap; rehire before end; same-day boundary cases; overlapping intervals | Rehire begins a new interval only under the documented boundary rule; invalid ordering/overlap fails closed with a generic conflict | Pure interval helper + API/DB |
| Event sequence | Start→end, start→end→rehire→end, duplicate end, rehire without ended service, second active start | Only documented transitions are accepted; duplicates or impossible transitions do not append partial rows | Pure transition helper + API/DB |
| Effective-date ordering | Older event submitted after a newer one; same effective date with different event/payload; adjacent end/start dates | Behavior follows an explicit version/sequence rule; no silent reordering, retroactive mutation, or inferred gap closure | API/DB |
| Date validation | Invalid calendar date, end earlier than start, date outside permitted domain, conflicting source dates | Invalid dates return the agreed generic validation/conflict response and create no service, audit, or receipt side effect | API/DB |
| Idempotent replay | Same `x-operation-id` and unchanged event body; altered effective date/reason/event with same ID; new ID for duplicate semantic event | Exact retry replays the same stored response once; changed payload conflicts; semantic duplicates follow an explicit rule and never create duplicate intervals | API/DB |
| Atomic conflict | Induce sequence/version conflict and inspect before/after service rows, operation receipt, audit, and any linked provenance | Conflict leaves all related rows and audit/receipt state unchanged; no partial end/start pair is committed | API/DB |

## Authorization, provenance, and privacy

| Area | Source cases after contract lands | Required invariant | Test layer |
| --- | --- | --- | --- |
| Company boundary | Authorized company actor; foreign-company employee/company identifiers | Cross-tenant reads and writes are denied generically and reveal no interval, reason, or source data | API/DB |
| Company and row scope | Company-wide service-history reader; authorized branch/row reader; same-company actor outside the employee's branch | Access follows the approved employee/history permission contract; row scope cannot expand to company-wide history | API/DB |
| Manager/reviewer separation | Requester creates a service event; same actor attempts to review/approve; distinct authorized reviewer acts | A requester cannot satisfy independent review where required; reviewer identity and decision are distinct and auditable | API/DB |
| Audit provenance | Create, end, rehire, correction/reversal (if contracted), and exact replay | Audit captures actor, event kind, effective date, recorded timestamp, source/reference, and version without storing private reason text in clear text where encryption is required | API/DB |
| Response privacy | Authorized and unauthorized history reads; private reason/source fields | Unauthorized responses omit IDs, names, reasons, source documents, and counts; no error or audit response leaks private field content | API/DB |
| Append-only history | Runtime attempts to update/delete a recorded service event or provenance row | Historical facts remain immutable; corrections append an explicitly linked correction/superseding record only if the API contract defines one | API/DB |

## No inference, backfill, or legal calculation

| Scenario | Required assertion |
| --- | --- |
| Legacy employee history | Existing `employee_history` `terminated`/`rehired` rows retain their original recorded timestamps; migration creates no fabricated effective dates or service intervals. |
| Hire date | Hire date alone is not converted into a service-history interval unless an explicit source event is submitted under the new contract. |
| Contract and compensation | Contract start/end, salary effective dates, compensation, or payroll rows are not silently used as service dates or wage basis. |
| Unknown/missing source | Missing effective date/source is rejected or remains explicitly unknown as the contract dictates; it is never filled from `occurred_at`, current employee status, or another subsystem. |
| Legal estimate boundary | These source cases assert date/provenance storage and validation only. They do not assert eligibility, service-credit rules, compensation basis, rates, deductions, rounding, or settlement amounts before an applicable legal source, independent specialist review, and owner approval. |

## Existing source coverage boundary

`backend/test/api_integration_test.dart` already has an employee lifecycle case
named `employee files encrypt private fields, enforce sensitive access, retain
history, and support rehire`. It changes employee status to `terminated`, then
back to `active` with a replacement `hire_date`, and checks the current
`hire_date`, version, and `employee_history.action` sequence (`terminated`,
`rehired`, and other profile/status actions). That is useful baseline coverage
for status history, authorization, and profile rehire behavior. It does not
establish an independent service interval, distinguish a service-effective
date from `occurred_at`, validate interval boundaries, or prove that the
historical `hire_date` was not reinterpreted as a service date.

Other existing `effective_on` cases in the integration suite belong to benefit
enrollment and other domain histories. They do not satisfy F41's employee
service-history contract. Keep the new cases isolated from those existing
domains and bind them to the schema/API fields W1 publishes.

## Synthetic fixture and cleanup requirements

- Use generated employees, companies/branches, events, users, and credentials; do not use real employee data or secrets.
- Keep fixtures isolated by company and a unique per-run suffix; record the creator and reviewer identities separately where relevant.
- Put deliberate conflicting/invalid inserts behind savepoints or transaction rollback. Restore any temporarily altered fixture state in `finally`.
- Clean up synthetic service records, audit/receipt/session rows, role grants, memberships, and synthetic users in foreign-key-safe order. Do not delete or rewrite existing production-shaped history to fabricate a test case.
- If append-only rows intentionally survive inside the isolated test database, document why and ensure the enclosing synthetic company/database cleanup removes them.

## Contract dependency and execution gate

Before converting rows into Dart cases, W1 must publish the exact migration/table and route contract, allowed event sequence, effective-date boundary semantics, correction policy, response fields, authorization gates, and audit fields. Preserve the distinction between effective date and recorded time. This matrix does not authorize a migration, API, legal calculation, or runtime fixture setup.

Tests/build/analyze/format/check/codegen/setup: **NOT RUN**.
