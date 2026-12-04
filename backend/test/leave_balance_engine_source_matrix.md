# F28 configurable accrual and immutable ledger source-test matrix

**Status:** B010 source plan for #338. The B009 policy-version foundation and
opaque editor in #325–#327 are already integrated; do not repeat their
storage/UI cases. Issue #338 now specifies the balance and accrual routes below.
W1's v1 contract and manager addenda are approved in #338 comments
7420466934/7420528226/7420571998 and manager approval 7420587523. Tests must
match that contract exactly. Tests remain NOT RUN.
Model record: `OWNER-CONFIRMED / RUNTIME UNVERIFIED` under #121; High applies
to these financial/security cases.

No legal rate, accrual amount, rounding outcome, cap, negative-balance limit,
eligibility precedence, or timing rule may be inferred by these tests. Each
numeric expectation must be derived from a named synthetic policy fixture that
sets every relevant choice explicitly.

## F28 policy and accrual engine

| Area | Source cases | Required invariant | Test layer |
| --- | --- | --- | --- |
| Eligibility | employee state, contract, and grade eligible/ineligible combinations; missing required attribute | Only explicitly eligible employees accrue; missing policy data fails closed without a ledger write | Pure rule tests + API/DB |
| Precedence | distinct configured precedence levels and equal-priority matches | A uniquely highest configured rule wins; ambiguous matches return a generic conflict with no write | Pure rule tests + API/DB |
| Cadence | monthly, annual, and explicitly configured custom periods | Exact accrual dates and amounts follow the fixture's cadence; no implicit cadence is chosen | Pure rule tests |
| Proration | configured hire/start and end boundaries, period edges, and partial periods | Only the approved fixture formula applies, including exact boundary handling | Pure rule tests |
| Day basis and rounding | calendar-day versus scheduled-workday basis; each supported rounding mode at half and edge values | The selected basis/mode is explicit and deterministic; no hidden default changes the result | Pure rule tests |
| Carryover and caps | carryover enabled/disabled, explicit cap, expiry date, and absent cap | Only configured carryover is retained; cap and expiry apply at configured boundaries; absent configuration does not invent a value | Pure rule tests + API/DB |
| Negative balance | disallowed, explicitly allowed with a configured limit, and at/beyond the limit | No negative balance without an explicit allowance; configured limits are enforced atomically | Pure rule tests + API/DB |
| Effective versions | policy change within a period, on a boundary, and retroactive-looking input | Posted ledger rows remain unchanged; only future unposted accrual uses the later effective version; past-effective policy writes follow an explicit conflict rule | API/DB |
| Opening import | first import, same `x-operation-id` replay, and altered payload under the same ID | One opening transaction per authorized source/scope; same payload replays; changed payload conflicts; actor/source/reviewer are audited | API/DB |
| Opening and adjustments | one-time opening import with explicit source/review metadata; authorized reasoned adjustment; repeated operation IDs | Opening source is explicit and reviewed; adjustments require the documented permission/reason; replay cannot create a duplicate entry | API/DB |
| Immutable ledger | attempted update/delete through runtime role; cross-tenant and out-of-scope reads | Entries are append-only and visible only within authorized company/branch and sensitive scope | API/DB |
| Idempotent accrual | same-operation replay, changed input, stale ledger version, concurrent duplicate accrual requests | One accrual result per accepted period; retries do not duplicate ledger/audit rows and stale/changed writes fail atomically | API/DB |
| Missing policy | leave type with no effective policy and employee with no eligible rule | Fail closed with a generic conflict and no balance/ledger/receipt mutation | API/DB |

Rule configuration source cases additionally validate the required non-empty
`eligible_service_states` (`in_service` and/or `terminated`), company selector
match-all behavior, explicit scheduled-workday holiday handling, reset anchors
for `none`/`capped` carryover, unit consistency across policy versions and
ledger entries, and monthly/annual effective-date boundary validation.

## Current route contract and source-case mapping

- Preserve policy history at
  `GET/POST /v1/companies/{company}/leaves/balance-policies`, with explicitly
  effective-dated versions and an object-valued `configuration`. An empty
  configuration remains valid history but never creates an accrual.
- Balance reads use
  `GET /v1/companies/{company}/employees/{employee}/leave-balances` with
  explicit `leave_type` and `as_of`. The first read contract returns
  `leave_type`, `as_of`, decimal-string `balance`, `unit`, integer
  `ledger_version`, `policy_version`, and `policy_effective_from`. No unique
  applicable rule or unresolved effective history returns generic 409
  `{"error":"leave_balance_unresolved"}` with no balance value; never
  substitute zero.
- Accrual writes use
  `POST /v1/companies/{company}/employees/{employee}/leave-balances/accruals`
  with explicit `leave_type`, `through_date`, `If-Match` ledger version, and
  `x-operation-id`. Assert exact replay, changed-input conflict, stale-version
  conflict, append-only period rows, and atomic no-side-effect failure.
- Opening preparation uses
  `POST .../leave-balances/opening-imports`; the independent review action uses
  `POST .../opening-imports/{request_id}/review`. Test distinct authenticated
  preparer/reviewer, approve/reject, one-time import, `If-Match`, same-operation
  replay, changed operation, ciphertext/provenance, and no ledger entry before
  approval. Do not trust caller-supplied reviewer identity.
- Adjustments use `POST .../leave-balances/adjustments` and require explicit
  signed nonzero amount, unit, effective date, source, reason, current
  `If-Match`, operation ID, and sensitive employee-management scope. Replay and
  stale/changed input must not duplicate or mutate prior entries.
- Keep test numeric expectations tied to synthetic, fully specified policy
  objects. Do not introduce Lebanon rates or default cadence, eligibility,
  date source, rounding, caps, carryover, expiry, or negative-balance values.

The first API source file should cover the case table above plus explicit
policy-effective version selection on either side of a boundary, same-period
single posting, and existing posted-row immutability after a later policy
version. Test complete periods only: monthly `effective_from` on day one,
annual on January 1, custom days anchored to the version's effective date. Use
synthetic F41 service events for eligibility; do not infer from mutable status,
hire date, or `occurred_at`. Assert explicit numeric calculations only from
fully specified policy objects and documented PostgreSQL numeric/rounding
order. Each rejected or replayed operation must compare ledger, audit, and
receipt snapshots before and after. Runtime source fixtures use synthetic
company/employee data and clean ledger, opening, adjustment, audit, and receipt
rows before employee/company fixtures.

## F29/EOS non-side-effect boundary for this task

| Scenario | Required assertion once contracts land |
| --- | --- |
| Accrual/read requests | Leave request rows, leave decisions/history, reservation/consumption state, and payroll rows do not change as a side effect of balance reads or accrual posting. |
| No F29 consumption | This slice does not add a reserve, release, consume, approve, cancel, or leave-request balance binding. Keep those operations blocked pending #181. |
| No end-of-service settlement | This slice does not calculate or post a termination/settlement payout, mutate F41 service-history events, or link the balance ledger to payroll. Keep those operations blocked pending #216 and legal review. |
| Atomicity | A missing/tied policy, failed accrual, replay, or stale ledger version leaves leave-request/decision, payroll, audit, receipt, and ledger counts unchanged except for the explicitly successful accrual receipt/ledger/audit rows. |

## W3 source checkpoints

- `api_integration_test.dart` now uses a fully specified schema-version-1
  annual company rule for policy-version tests. It rejects an empty required
  service-state list, scheduled-workday basis without an explicit holiday
  treatment, and an annual effective date outside January 1. The accepted
  empty configuration object remains a separate history-only case.
- The balance GET source case seeds an explicit F41 `service_started` event
  matching the synthetic hire date, then reads a date for which no effective
  policy exists. It asserts generic unresolved 409 without balance fields, no
  service-history mutation, no ledger/leave/payroll rows, and denial for
  cross-company, company-without-sensitive, and branch-without-sensitive
  readers. Its synthetic event is removed by existing per-employee teardown.
- `employee_leave_balance_view_widget_test.dart` covers explicit leave type and
  as-of query values, unchanged decimal text, clearing a prior value on
  unresolved 409, and no balance request without sensitive read. It depends on
  the profile tab/view merged by PR #339 into `batch/B010` at `4fcdfa2` and is
  source-only.
- The annual accrual source case uses a fully explicit 12.50-day rule and
  verifies period dates, policy/rule/version provenance, scale-6 ledger value,
  first posting, exact operation replay, changed-input and stale-version
  conflicts, duplicate-period no-op, old-version balance stability after a new
  effective version, unresolved missing service history, and runtime
  append-only update/delete rejection. It also compares leave, payroll, and
  service-history side effects.
- Opening-import sources cover pending preparation without a ledger row,
  exact pending queue shape and decrypted provenance for manage+sensitive
  callers, per-row `ledger_version` passed unchanged in `If-Match`, missing and
  stale version conflicts, query rejection, permission denial, duplicate
  pending prevention, distinct reviewer approval, submitter self-review
  denial, rejected request without a ledger row, single opening per leave type,
  same-operation replay, changed-input conflict, and source/reason encryption
  at rest with no leakage into receipts or audit details.
- Two independent `x-operation-id` preparations are submitted concurrently
  for the same synthetic employee and leave type; the source assertions require
  one 201 pending request, one generic 409, one request row, and no receipt for
  the losing transaction.
- A scoped ledger privilege failure is induced by revoking only the synthetic
  test runtime role's SELECT on the ledger; the balance GET must map SQLSTATE
  42501 to generic 403 without leaking the database error. The grant is
  restored in `finally`.
- Adjustment sources use an explicit `maximum_debt: 5.00` policy and show the
  exact boundary adjustment to `-5.00` succeeds, while an additional `-0.01`
  fails without a ledger, audit, or receipt write. They also cover exact replay,
  changed-input and stale-version conflicts, invalid effective date, encrypted
  source/reason, and no provenance leakage into the response, receipt, or audit.
- Balance GET with a valid employee and an effective rule whose explicit
  expiry/carryover/cap settings are pending #342 must return only the recorded
  ledger total and leave ledger/audit counts unchanged. A separate
  scheduled-workday policy with no effective schedule history must return
  generic unresolved 409 without a balance. Contract selector policy creation
  is asserted as 400 with no saved policy/receipt while #345 is unresolved.
- These API sources depend on W1's migration/route milestone, now integrated
  into `batch/B010` at #347 / `2dc6e23`. The fixture teardown removes opening
  review, ledger, opening request, and policy rows in FK order; it disables
  only the synthetic append-only cleanup triggers within the cleanup
  transaction and restores them. Tests remain NOT RUN, so this records source
  coverage only and no functional acceptance.
- Exact proration/rounding and scheduled-holiday accrual calculations,
  selector precedence/tie (other than contract reject), expiry/reset/cap
  accrual combinations, and concurrent accrual/replay assertions remain to be
  added against the resolved W1/#342 behavior.

**Execution status:** all source tests above are **NOT RUN**.

## Current source coverage boundary

PR #327 covers the existing storage contract: opaque JSON-object validation,
optional leave-type filtering, effective-dated per-type immutable versions,
same-date conflicts, idempotent replay, tenant/permission checks, audit, and the
absence of invented rows before the first save. Those tests intentionally do
not assert any calculation or ledger behavior above. F29 coupling tests should
be added with the corresponding reservation/decision API owner and source
fixtures, without changing the existing leave-decision behavior by inference.
