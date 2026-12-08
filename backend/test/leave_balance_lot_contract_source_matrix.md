# F28 lot-allocation and contract-eligibility source matrix

**Scope:** approved owner decisions #342 comment 7421765628 and #345 comment
7421766500, applied to the F28 v1 contract in #338. W1 migration113 and
migration115 schema/API are integrated into batch/B010 and synced to
`d4e18f6`.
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
  all remaining eligible accrual lots; `capped` reduces only excess. V1 reset
  sources are accrual lots only; a remaining opening/positive-adjustment lot
  makes reset resolution fail closed. At a shared reset and accrual boundary
  the reset runs first, then accrual, then balance cap. A `policy_year` anchor
  recurs annually from the policy `effective_from` date.
- For a negative adjustment under a non-expiring rule, clients omit target
  allocations and the server allocates the source-backed portion oldest-first;
  any permitted debt remainder stays ledger-only. An expiring rule requires
  explicit targets whose amounts sum exactly to the absolute adjustment, and
  unavailable source capacity conflicts atomically. Balance caps still use
  available positive lots after earlier reductions.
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
| Expiry ownership | Seed two synthetic accrual lots. Expire the first on `expires_on`; only that lot’s remaining amount is allocated. Assert `allocation_target_lot_id` and the allocation row point to the positive source lot, not the negative expiry ledger row. | W1 PR #354 at `db98b32` includes the source-target guard; merge `ffb0fd4` is included in current batch/B010@`d4e18f6`. |
| Expiry after earlier reduction | Apply an explicit adjustment allocation to an expiring lot, then process its expiry. Expiry is bounded by that lot’s remaining availability; total allocations never exceed its original amount. | `expiry` effective date is the lot `expires_on`; zero-remainder event emission awaits final source behavior. |
| Oldest-first reset | With distinct dated lots and `carryover.mode=none`, reset allocates remaining accrual lots from oldest to newer lots. A separate mixed-source fixture leaves a positive-adjustment lot and asserts reset failure has no writes. | Exact `carryover_expiry` event effective date is the reset boundary; reset source is accrual-only under v1. |
| Recurring policy-year reset | An accrual-only policy with `reset_anchor=policy_year` produces resets on later annual anniversaries of `effective_from`, not only on the initial version date. | Effective date is frozen; source case covers two later anniversaries. |
| Leap-day policy-year anchor | A Feb 29 policy-year anchor reaches a non-leap anniversary without inventing Feb 28 or Mar 1; accrual fails closed with no ledger, audit, or receipt writes. | W1's current implementation treats a normalized anniversary as unresolved. |
| Oldest-first carryover/cap | With fully specified synthetic rules, capped carryover reduces only excess over the cap; `balance_cap` reduces post-accrual excess. Distinct lot dates prove oldest eligible accrual lots are selected first. Balance cap also uses available positive-adjustment lots. | W1 orders by effective date then source-ledger UUID. |
| Explicit negative adjustment | With expiry enabled, omitted target allocations fail atomically. A successful negative adjustment uses `allocations:[{lot_id,amount}]` whose positive amounts total the absolute adjustment and reference available same-company/employee/type/unit lots. | Route remains `POST .../leave-balances/adjustments`; W1 shared the request seam. |
| Non-expiring negative adjustment | Client allocations are rejected; server allocation consumes the oldest source lots up to the available amount, leaving permitted debt remainder ledger-only. A later cap uses only remaining lot availability. | Adjustment response retains the frozen ledger-entry shape without allocation details. |
| Invalid allocation | Over-allocation, cross-employee/company target, wrong unit, expired/unavailable target, or malformed allocation fails closed with no partial ledger/allocation/audit/receipt mutation. Duplicate target references are rejected at request parsing; unavailable scoped targets conflict generically. | Malformed/duplicate target is invalid 400; unavailable targets use `employee_conflict` 409. The guards are in #354 and are integrated into batch/B010. |
| Stale / replay | Stale ledger version and changed-input reuse of an operation ID do not mutate lots or ledger. Exact same-operation replay returns the same response and does not add another allocation. | Existing `If-Match` and `x-operation-id` adjustment contract applies. |
| As-of lot availability | A future-dated reduction allocation does not consume a source lot before the reduction ledger event's `effective_on`; historical balance and available-source projection remain at the prior cutoff amount. | Allocation history is joined to its reduction event and cutoff by effective date. |
| Concurrent reduction | Two synthetic operations competing for the same remaining lot serialize under the ledger lock/version checks. At most one uses the same available amount; final lot remainder is nonnegative and ledger/allocation totals reconcile. | Use deterministic `Future.wait` source fixture; no test execution. |
| No double spend / F29 boundary | Read/accrual/expiry/reset/cap/adjustment operations do not create reservation/consume/release events or alter leave requests/payroll. | Keep F29 consumption entirely out of this test slice. |

### Migration and storage security trace

| Invariant | #354 migration source | #353 source assertion |
|---|---|---|
| Runtime role privilege boundary | `db/migrations/113_employee_leave_balance_lots.sql` grants lot read and allocation read/append, then revokes UPDATE/DELETE; `tools/start-dev-db.ps1` and `deploy/host/grant-runtime-role.sql` repeat the post-role grants. | The lot integration source now pins `hr_dev_api` privileges to lot SELECT only and allocation SELECT/INSERT, with INSERT on lots and UPDATE/DELETE on both tables denied (`api_integration_test.dart` in the lot case). NOT RUN. |
| Append-only source records | Migration 113 installs immutable UPDATE/DELETE triggers for lots and allocations, plus allocation and deferred ledger-total guards. | The lot case attempts UPDATE and DELETE on both lot tables and expects each statement to fail; allocation and ledger totals are queried around rejected API operations. NOT RUN. |
| Safe upgrade / no invented history | Migration 113 backfills positive opening/accrual/adjustment source rows, requires exact accrual policy/expiry provenance, and aborts if unallocated historical reductions exist. It does not guess which lot a previous reduction consumed. | This is traced to migration source only. The API integration fixture runs against an already-migrated schema and does not execute/replay migrations; migration-upgrade behavior has no executable source assertion in #353. NOT RUN. |
| Row scope and no lot disclosure | Both lot tables use employee row-scope RLS with sensitive-read requirements; allocation insert additionally requires row-scoped manage, authenticated actor, and current operation ID. Balance GET does not project lot metadata. | Successful scoped API accrual/adjustment cases exercise the runtime path; balance GET asserts `lots`, `allocations`, and `lot_id` are absent. The direct storage RLS predicate is evidenced by migration source rather than a role-switched direct-query case. NOT RUN. |

## Contract-selector effective-history cases

The owner-approved contract in #345 comment 7423833560 is an additive,
append-only `hr.employee_contract_eligibility_event` source. W1's posted
contract names `company_id`, `employee_id`, `contract_id`, explicit
`effective_on`, `eligibility` (`eligible` or `ineligible`), per-contract
`event_version`, operation UUID, actor, and recorded timestamp, with a
company/employee/contract composite foreign key. No backfill is allowed.
Collection/detail APIs and mutation payloads follow that comment's frozen
schema; this matrix introduces no additional route, key, or response shape.

| Case | Source-level assertion | Contract detail / source boundary |
|---|---|---|
| Explicit date boundary | A contract with an event before the evaluation date, on the date, and after it resolves from the latest event whose `effective_on` is at or before the accrual date. The later event cannot change an earlier as-of result. | The published event key is `effective_on`; policy resolution uses the accrual evaluation date. |
| No inferred history / no backfill | A new or legacy contract without an explicit event remains unknown. Never infer eligibility from mutable current status, `occurred_at`, encrypted revisions, or current `starts_on`/`ends_on`; migration adds no historical events. | Effective status only comes from approved explicit events. |
| Contract interval and ownership | Event writes validate contract belongs to the same company and employee and the explicit date lies within the contract interval (`starts_on` and `ends_on` inclusive; open end has no upper limit). Cross-employee/company IDs cannot be used to resolve or mutate another person's rule. | Composite company/employee/contract FK and published route contract; failures remain non-enumerating. |
| Chronology and ambiguity | Per-contract event version increments under `If-Match`; duplicate effective dates and inconsistent/backfilled event order are rejected or fail closed. Any overlap/gap ambiguity in the derived eligibility timeline leaves the as-of contract state unresolved. | The approved source is an effective-dated point-event stream; do not invent an `effective_to` field or interval model. |
| Authorization and append-only | GET uses scoped `employee.read_sensitive`; POST uses scoped `employee.manage` plus `employee.read_sensitive`. Source is append-only, actor/operation recorded, and there is no update/delete or historical-correction path. | Route names and body/envelope fields follow the frozen #345 comment only. |
| Missing or ambiguous as-of eligibility | A missing event for a higher-priority contract selector leaves the result unresolved even when a lower-priority company selector matches; no ledger, audit, or operation receipt is written. | Compare protected event/ledger rows, all branch-actor audit rows, and branch-actor receipt counts before and after the unresolved accrual. |
| No precedence invention | Contract eligibility resolves only whether the specifically selected contract is eligible as of the accrual date. It does not modify or add priority rules from #175; only existing approved precedence behavior may be referenced. | Do not assert a new tie-break or precedence order in this matrix. |

## Pinned implementation and source evidence

| Frozen requirement | #356 implementation evidence (`56059f5`) | #353 source evidence (current W3 branch) |
|---|---|---|
| Additive schema / no backfill | `db/migrations/115_employee_contract_eligibility_events.sql:3–24` defines the event columns, composite contract/employee keys, version/date uniqueness, and as-of index. The migration creates the table without copying status, `occurred_at`, or prior contract data. | The fixture creates a signed contract with an empty event stream and checks the empty GET envelope/version (`api_integration_test.dart` around lines 28914–29010 and 29096–29101). |
| Exact API shapes | `employee_contract_eligibility_request.dart:16–77` binds the frozen path, GET, exact POST body keys, status, and response delegation. `employee_contract_eligibility_events.dart:52–65,185–195` returns `{events,version}` and `{event,version}`; event keys are `id,event_version,effective_on,eligibility,actor_id,recorded_at`. | Exact envelope and event key/value assertions cover empty, scoped, populated and replayed responses (`api_integration_test.dart` around lines 29096–29121, 29210–29260, 29308–29331, and 29443–29486). |
| Scoped authorization / append-only | Migration `115:26–34,95–119` restricts reads to row-scoped `employee.read_sensitive`, writes to row-scoped manage plus sensitive, and prevents updates/deletes. Data layer `employee_contract_eligibility_events.dart:19–21,77–84` applies those same scopes. | Sensitive-only and manage-only actors exercise the read/write split with no side effects; a combined branch actor succeeds in-scope and is denied out-of-branch. The fixture also checks runtime UPDATE/DELETE privileges (`api_integration_test.dart` around lines 29102–29177, 29580–29634, and 29778–29784). |
| Explicit dates / inclusive ownership interval | Request parser `employee_contract_eligibility_request.dart:55–76,122–149` accepts only `eligibility` and `effective_on` and validates a real ISO date. Data layer `employee_contract_eligibility_events.dart:94–119` validates target and inclusive contract dates; migration guard `115:59–75` repeats target/date validation. | Start and end dates are accepted; dates before and after are rejected. The signed-without-event case confirms status alone does not provide eligibility (`api_integration_test.dart` around lines 28914–29010, 29185–29200, and 29385–29418). |
| Version, chronology, idempotency | Data layer locks target rows and checks expected version and strictly increasing dates (`employee_contract_eligibility_events.dart:94–141`). Migration guard and unique constraints recheck version/date (`115:14–20,59–85`). `IdempotentOperations.apply` reauthorizes before receipt replay and returns the prior response only when canonical input and scope match. | Same request/key returns the exact POST response with one event and one audit; stale version, duplicate date, and out-of-order writes conflict without receipt or data changes (`api_integration_test.dart` around lines 29210–29285 and 29345–29418). |
| Audit atomicity and privacy | Event insert and `employee.contract_eligibility_recorded` audit insert share the mutation transaction (`employee_contract_eligibility_events.dart:142–195`); audit details omit free-text or contract payload. The receipt is committed by the same `IdempotentOperations.apply` transaction. | Test checks exactly one audit row, contract resource, exact allowed detail keys/values, and no duplicate audit after replay; rejected appends leave audit/event/ledger/receipt counts unchanged (`api_integration_test.dart` around lines 29252–29285 and 29345–29418). |
| As-of resolver / exact employee scope | Engine queries the contract under exact company, employee, and selected contract IDs, then reads the latest event whose `effective_on <= date`. In-interval missing history is `null` and fails closed when its priority could win; a missing key from the exact employee query is a known nonmatch, so a hidden other-employee contract cannot leak into this employee's resolution (`employee_leave_balance_engine.dart:1013–1134`; `leave_balance_contract_eligibility_scope_source_test.dart`). | A higher-priority contract rule with no event and a lower-priority company rule returns unresolved without writes (`api_integration_test.dart:29012–29045,29257–29275`); the hidden other-employee contract resolves to company fallback; later events do not alter earlier as-of balances; ended contracts do not block company fallback; #175 holiday-rule rows remain unchanged (`api_integration_test.dart:29489–29849`). Source assertions cover exact company+employee+contract scope, effective-date ordering, the missing-key `false` branch, and null-history fail-closed behavior. |
| Company/employee/branch isolation | Composite FK plus company/employee/contract predicates protect reads and writes (`115:17–20`; `employee_contract_eligibility_events.dart:22–35,94–112`). The mutation operation is employee-scoped to both manage and sensitive permissions. | Foreign-company GET/POST and no-side-effect snapshots (`api_integration_test.dart:29198–29256`), wrong-employee GET/POST (`29491–29512`), and out-of-branch GET/POST/accrual (`29652–29706`) are covered. |

**Coverage status:** The source now includes a direct foreign-company POST denial with event, ledger, audit, and receipt snapshots, and a higher-priority contract rule with missing in-interval history plus a lower-priority company fallback. The latter proves unknown is not treated as false. No remaining #345 traceability gap is identified. Tests remain NOT RUN.

The source cases are now present in `api_integration_test.dart` under
`F28 contract eligibility events are explicitly dated, scoped, and fail closed
when missing`. They use only the frozen event request keys and response
envelopes. The fixture verifies version 0 empty history, no-event resolver
failure for a signed contract with unchanged event/ledger rows, branch-actor
audit/receipt snapshots, and no receipt for the accrual operation despite a
lower-priority company fallback (status is not inferred and unknown is not false),
eligible events on both inclusive contract bounds, as-of behavior unaffected
by a later event, exact operation replay,
duplicate-date/stale-version rejection, before/after-interval rejection,
employee and company isolation including a denied foreign-company POST with
unchanged event, ledger, audit, and receipt snapshots, a same-company contract
owned by another
employee becoming a nonmatch instead of masking a lower-priority company rule,
an eligible contract selector becoming a nonmatch after its inclusive `ends_on`
date with the company fallback selected, and a same-company foreign-employee
contract hidden by branch RLS becoming a nonmatch rather than unresolved. It
also covers audit/event rollback, append-only runtime privileges, and that
creating contract eligibility history leaves the #175 holiday-rule source
unchanged. The test source depends on W1 migration115/routes and remains NOT
RUN. A synthetic branch role with row-scoped manage+sensitive permissions reads
and appends the in-scope employee's events, accrues through that contract rule,
and is denied out-of-branch GET, POST, and accrual without receipts or side
effects. Separate in-scope branch actors cover the permission split:
`employee.read_sensitive` alone can GET but cannot POST, while
`employee.manage` alone can neither GET nor POST; rejected mutations leave
event, ledger, audit, and receipt counts unchanged. The successful append also
asserts exactly one audit row with the contract UUID as resource and only the
approved employee/event/version/date/eligibility fields and values; replay
leaves that audit count at one. Response assertions pin the exact `{events,
version}` and `{event,version}` envelopes and the event keys `id`,
`event_version`, `effective_on`, `eligibility`, `actor_id`, and `recorded_at`,
including their values across create and subsequent GET.

## Source status

- Approved lot semantics: #342 owner decision; W1 migration113 source is in
  PR #354 at `db98b32`, merged by `ffb0fd4` and included in current
  batch/B010@`d4e18f6`.
- Approved effective-dated contract source: #345 owner decision; W1's corrected
  migration115/API source is PR #356 at `56059f5`, integrated into batch/B010
  at `d4e18f6`. #353's response-shape and source cases are present in the test
  branch. All sources are NOT RUN.
- Executable lot-allocation integration coverage is in
  `api_integration_test.dart`, including source-lot expiry, explicit negative
  allocation, same-key replay/input change, stale version, competing
  reductions, FIFO carryover `none`/`capped`, recurring `policy_year`,
  leap-day fail-closed behavior, mixed-source reset failure, server FIFO for
  non-expiring negative adjustments, allocation invalid cases, as-of cutoff,
  and FIFO balance cap. It is aligned to W1's migration113 names/guards, which
  are integrated into batch/B010. The #345 source uses the named event table
  and migration115 cleanup trigger in the owner savepoint; both migrations are
  present in the current base. Sources remain NOT RUN.
- Tests/build/analyze/format/check/codegen/setup: **NOT RUN**.
- Functional acceptance: **NOT CLAIMED**.
