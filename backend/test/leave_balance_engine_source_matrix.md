# F28 balance engine and F29 consumer source-test matrix

**Status:** planning matrix only. Policy version storage and the desktop form in
PRs #325–#327 preserve opaque configuration. They do not yet define accrual,
carryover, ledger, reservation, or leave-consumption contracts. Keep these cases
NOT IMPLEMENTED until the engine/API contracts land. Tests remain NOT RUN under
the owner gate.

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
| Adjustments and reversals | reasonless adjustment, authorized adjustment, reviewer separation, reversal replay | A reason and independent reviewer are required; reversal appends a compensating entry and never edits the original | API/DB |
| Immutable ledger | attempted update/delete through runtime role; cross-tenant and out-of-scope reads | Entries are append-only and visible only within authorized company/branch and sensitive scope | API/DB |
| Idempotent balance transitions | reserve, release, consume, repeated operation IDs, concurrent duplicate attempts | A reservation is applied/released/consumed once; concurrent requests cannot double-debit or exceed available balance | API/DB |
| Missing policy | leave type with no effective policy and employee with no eligible rule | Fail closed with a generic conflict and no balance/ledger/receipt mutation | API/DB |

## F29 leave-request integration

| Scenario | Required assertion once contracts land |
| --- | --- |
| Pending request and replay | A pending request does not consume balance; retrying request creation does not reserve twice. |
| Approval | The approved decision and the explicitly contracted reserve/consume transition are atomic; a replay does not debit again. |
| Rejection or cancellation | Any existing reservation is released once; no historical ledger entry is deleted or rewritten. |
| Request edit after reservation | Stale reservations are not silently reused; behavior follows an explicit version/operation contract. |
| Concurrent approvals | Duplicate/concurrent approval cannot double-consume or create a negative balance outside configured policy. |
| No effective policy | Request decision cannot silently invent an entitlement or default balance; return the agreed generic conflict and preserve request/ledger state. |
| Scope and privacy | Cross-company or unauthorized branch users cannot list balances, inspect ledger/review details, or mutate reservations. |

## Current source coverage boundary

PR #327 covers the existing storage contract: opaque JSON-object validation,
optional leave-type filtering, effective-dated per-type immutable versions,
same-date conflicts, idempotent replay, tenant/permission checks, audit, and the
absence of invented rows before the first save. Those tests intentionally do
not assert any calculation or ledger behavior above. F29 coupling tests should
be added with the corresponding reservation/decision API owner and source
fixtures, without changing the existing leave-decision behavior by inference.
