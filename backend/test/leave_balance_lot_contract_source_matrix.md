# F28 lot-allocation and contract-eligibility source matrix

**Scope:** approved owner decisions #342 comment 7421765628 and #345 comment
7421766500, applied to the F28 v1 contract in #338. This is a
contract-level source matrix while W1 publishes the migration/API seams. It
intentionally names no new table, trigger, route, or cleanup operation.
Fixtures must be synthetic. Tests are **NOT RUN**; this is not functional
acceptance.

Model record: `OWNER-CONFIRMED / RUNTIME UNVERIFIED` under #121; High applies to
these financial/security cases.

## Approved invariants

- Each successful positive accrual creates an immutable accrual lot. Expiry may
  reduce only the unconsumed remainder of its own lot.
- Automatic reductions caused by reset/carryover/cap allocate oldest eligible
  accrual lots first in a deterministic order. Tests with distinct lot dates
  must assert oldest-first; any equal-date tie-break must be specified by W1
  before a test asserts it.
- When expiry is enabled, a negative adjustment must explicitly allocate its
  reduction to target lots. Allocations cannot exceed target-lot availability;
  no lot can go negative or be reduced twice. Allocation and ledger writes are
  atomic under the same lock/version/idempotency/company-scope controls.
- F29 reservation, release, consumption, and leave-request binding remain out
  of scope under #181.
- Contract eligibility must come from an additional append-only,
  effective-dated source. Use an explicit effective date and verify the
  contract belongs to the employee and company. Never infer effective dates
  from `occurred_at`, mutable current status, or encrypted legacy history.
- Missing history, gaps, overlaps, inconsistent event order, or ambiguous
  as-of eligibility fail closed. The accepted contract selector is retained;
  it must resolve from this approved source rather than be silently rejected
  or accepted as an always-unresolved rule.

## Accrual-lot allocation cases

| Case | Source-level assertion | Contract detail to freeze before executable DB assertions |
|---|---|---|
| Lot provenance | A successful positive accrual produces a distinct immutable lot tied to its employee, company, policy version/rule, period, unit, and accepted operation. Its available amount begins at the posted accrual amount. | W1 route/response fields and persistence seam. |
| Expiry ownership | Seed two synthetic accrual lots. Expire the first on its configured date; only that lot’s remaining amount decreases. A later lot’s available amount is unchanged even if aggregate balance is sufficient. | Exact event shape and whether zero remainder emits no-op metadata or no event. |
| Expiry after earlier reduction | Apply an approved reset/cap reduction to an expiring lot, then its expiry. Expiry is bounded by that lot’s remaining availability; total reductions never exceed its original amount. | Source links between automatic reduction and lot allocation. |
| Oldest-first reset | With distinct dated lots and an explicit reset amount, allocation consumes the oldest eligible lot(s) first; newer lot availability remains until older availability is exhausted. | Eligibility window and deterministic ordering field. |
| Oldest-first carryover/cap | With a fully specified synthetic policy and distinct lot dates, carryover/cap reductions consume oldest eligible lots first and preserve newer eligible availability. | Reset/cap boundary semantics already frozen in #338/#342. |
| Explicit negative adjustment | With expiry enabled, missing target allocations fail atomically. A fully specified set of target-lot allocations succeeds only when every target belongs to the same company/employee/unit and has sufficient unallocated availability. | Exact adjustment body/response and allocation key names. |
| Invalid allocation | Over-allocation, cross-employee/company target, wrong unit, expired/unavailable target, or malformed allocation fails closed with generic conflict and no partial ledger/allocation/audit/receipt mutation. Duplicate references cannot double-count a lot; assert source-defined normalization/rejection after W1 freezes it. | Error mapping and route-level validation seam. |
| Stale / replay | Stale ledger version and changed-input reuse of an operation ID do not mutate lots or ledger. Exact same-operation replay returns the same safe response and does not add a second allocation. | Whether the replay response exposes allocation IDs or only safe ledger facts. |
| Concurrent reduction | Two synthetic operations competing for the same remaining lot serialize under lock/version checks. At most one can consume the same units; the final per-lot remainder is nonnegative and aggregate totals reconcile. | Deterministic harness seam and accepted conflict status; no race assertion until W1 exposes it. |
| No double spend / F29 boundary | Read/accrual/expiry/reset/cap/adjustment operations do not create reservation/consume/release events or alter leave requests/payroll. | Keep F29 consumption entirely out of this test slice. |

## Contract-selector effective-history cases

| Case | Source-level assertion | Contract detail to freeze before executable DB assertions |
|---|---|---|
| Explicit date boundary | Seed an explicit contract eligibility event and query/accrue on dates before, at, and after its effective date. Resolution follows the documented `effective_on` boundary convention and ignores the later event for earlier as-of dates. | Event types, transition model, and inclusive/exclusive boundary. |
| As-of contract match | A contract selector resolves only when the explicit history proves that the referenced same-company, same-employee contract is eligible at the F28 selector evaluation date. | Linkage and selector evaluation date follow F28 period/proration rules. |
| Event order / continuity | Valid explicit state changes in date order resolve; duplicate or invalid transitions, overlapping eligible intervals, contradictory same-date events, or a gap that leaves eligibility unknown fail closed. | Event ordering rules and any domain-specific state set; do not invent statuses. |
| Missing history | Existing contract with no effective-dated event source is unresolved. Do not fall back to mutable `status`, `starts_on`/`ends_on` alone, `occurred_at`, or decrypted prior revisions. | Generic unresolved API error from existing F28 contract. |
| Employee/company ownership | A contract event or rule whose contract belongs to another employee/company is rejected without disclosure. A cross-company target cannot be used to resolve or mutate the current employee’s rule. | Exact 403/404 mapping and route shape. |
| Authorization and RLS | Reads/writes are constrained to current company/employee/branch permissions and sensitive access; cross-scope IDs cannot enumerate event existence. Event records are append-only and audited with actor and event identifiers. | Permission names, event table/trigger seam, and privacy projection. |
| Fail-closed side effects | Any missing/ambiguous timeline or unauthorized target returns the generic conflict/denied shape and leaves ledger, contract-event history, audit, and operation receipt unchanged. | Exact counters/tables once W1 publishes the implementation. |
| No precedence invention | Contract resolution does not alter the approved selector-priority rules. Tests assert only explicitly configured contract matches and leave unapproved tie/precedence behavior unresolved. | No new selector priority rule is inferred here. |

## Source status

- Approved lot semantics: #342 owner decision; no migration/API seam assumed.
- Approved effective-dated contract source: #345 owner decision; exact event
  schema/status model is pending W1.
- Executable integration cases and cleanup are intentionally pending those
  source seams so no table names, mutation paths, or cleanup triggers are
  guessed.
- Tests/build/analyze/format/check/codegen/setup: **NOT RUN**.
- Functional acceptance: **NOT CLAIMED**.
