# F28 lot-allocation and contract-eligibility source matrix

**Scope:** approved owner decisions #342 comment 7421765628 and #345 comment
7421766500, applied to the F28 v1 contract in #338. The lot section reflects
W1's proposed migration113 schema and API seam; the effective-contract-event
section remains semantic until W1 publishes that source. Fixtures must be
synthetic. Tests are **NOT RUN**; this is not functional acceptance.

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
- W1's migration113 source proposal keeps the ledger canonical and adds
  `hr.employee_leave_balance_lot` and
  `hr.employee_leave_balance_lot_allocation`. A lot is trigger-created from a
  positive opening, accrual, or adjustment ledger event; `lot.id` is the
  source ledger UUID. Expiring accrual lots record `expires_on`. Allocation
  records link one reduction ledger event to one target lot with a positive
  amount and authenticated operation/actor. Expiry rows carry
  `allocation_target_lot_id`, the positive source lot ID, separate from the
  negative reduction ledger row ID.
- The existing adjustment POST accepts optional `allocations:[{lot_id,amount}]`:
  it is required for a negative adjustment when the selected rule uses
  `expiry.after_days` and the allocation amounts must sum to the absolute
  adjustment; it is omitted for positive or non-expiring negative adjustments.
  Accrual responses include allocations on each automatic reduction entry;
  the balance GET exposes no lot IDs or allocation details.
- Current deterministic reduction order is `effective_on`, then source ledger
  ID. Expiry runs only against its named source lot. Carryover `none` reduces
  all remaining carryover; `capped` reduces only excess. At a shared reset and
  accrual boundary the reset runs first, then accrual, then balance cap.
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
| Lot provenance | A successful positive accrual produces a distinct immutable `employee_leave_balance_lot` tied through `source_ledger_id` to its employee, company, policy version/rule, period, unit, and accepted operation. Its `original_amount` begins at the posted accrual amount. | W1 has shared the migration113 fields/trigger names; use only trigger-created lots. |
| Expiry ownership | Seed two synthetic accrual lots. Expire the first on `expires_on`; only that lot’s remaining amount is allocated. Assert `allocation_target_lot_id` and the allocation row point to the positive source lot, not the negative expiry ledger row. | W1 is correcting the expiry source-target validation seam; migration113 source is not yet merged. |
| Expiry after earlier reduction | Apply an explicit adjustment allocation to an expiring lot, then process its expiry. Expiry is bounded by that lot’s remaining availability; total allocations never exceed its original amount. | `expiry` effective date is the lot `expires_on`; zero-remainder event emission awaits final source behavior. |
| Oldest-first reset | With distinct dated lots and `carryover.mode=none`, reset allocates all remaining carryover from oldest to newer lots in deterministic order. | Exact `carryover_expiry` event effective date is the selected reset boundary. |
| Oldest-first carryover/cap | With fully specified synthetic rules, `carryover.mode=capped` reduces only excess over the cap; `balance_cap` reduces post-accrual excess. Distinct lot dates prove oldest eligible lots are selected first. | W1 proposes ordering by effective date then source-ledger UUID. |
| Explicit negative adjustment | With expiry enabled, omitted target allocations fail atomically. A successful negative adjustment uses `allocations:[{lot_id,amount}]` whose positive amounts total the absolute adjustment and reference available same-company/employee/type/unit lots. | Route remains `POST .../leave-balances/adjustments`; W1 shared the request seam. |
| Invalid allocation | Over-allocation, cross-employee/company target, wrong unit, expired/unavailable target, or malformed allocation fails closed with generic conflict and no partial ledger/allocation/audit/receipt mutation. Duplicate references cannot double-count a lot. | `employee_conflict` for 409; W1 migration113 guards are still being drafted. |
| Stale / replay | Stale ledger version and changed-input reuse of an operation ID do not mutate lots or ledger. Exact same-operation replay returns the same response and does not add another allocation. | Existing `If-Match` and `x-operation-id` adjustment contract applies. |
| Concurrent reduction | Two synthetic operations competing for the same remaining lot serialize under the ledger lock/version checks. At most one uses the same available amount; final lot remainder is nonnegative and ledger/allocation totals reconcile. | Use deterministic `Future.wait` source fixture; no test execution. |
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

- Approved lot semantics: #342 owner decision; W1 migration113 source proposal
  is reflected above, but migration113 is not yet merged.
- Approved effective-dated contract source: #345 owner decision; exact event
  schema/status model is pending W1.
- Executable lot-allocation integration coverage is in
  `api_integration_test.dart`, including source-lot expiry, explicit negative
  allocation, same-key replay/input change, stale version, competing
  reductions, FIFO carryover `none`/`capped`, and FIFO balance cap. It is
  aligned to W1's proposed migration113 names/guards and remains dependent on
  that migration being integrated. The #345 contract-event schema and cleanup
  seam remain pending; no contract-event table or route is guessed.
- Tests/build/analyze/format/check/codegen/setup: **NOT RUN**.
- Functional acceptance: **NOT CLAIMED**.
