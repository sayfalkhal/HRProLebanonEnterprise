# F42 configurable per-claim limits — source contract matrix

Status: implementation source coverage is written and **NOT RUN**. This PR is test-only; no test, build, analyze, format, or setup command was executed.

| Area | Required source invariant | Evidence |
|---|---|---|
| Configuration route and scope | `GET/POST/PATCH /v1/companies/{company}/expense-claim-limits` accepts only one optional `branch_id`; exact body branch must match query scope; duplicate or unexpected query keys fail closed. | `ExpenseClaimRequest` route, query and DTO source assertions. |
| Config authorization and audit | Only `expense.claim.configure` at the exact company/branch scope can read or mutate policies; create/update use operation receipts, versions and append-only config events. | `ExpenseClaimLimits`/`ExpenseClaimRequest` source assertions and migration124 audit/RLS checks. |
| Rule matching | Exact company/branch, category and currency. A current fixed `hr.job_title` rule wins; otherwise use the general rule at the same exact scope. Never fall back from branch to company. | Migration124 resolver assertions for job-title and general selectors. |
| Ambiguity | More than one effective rule at the selected specificity returns a conflict; overlapping active configuration windows are rejected under a matching scope lock. | Migration124 resolver and policy-guard assertions. |
| Money | Amounts are plain decimal strings parsed to SQL `numeric`; same-currency exact comparison rejects only `claim_amount > maximum_amount`, so equality is allowed. No FX or rounding is introduced. | Request parser and migration124 `numeric` resolver assertions. |
| Missing vs unlimited | Explicit `unlimited` with `maximum_amount=null` is distinct from no policy; no matching rule blocks submit/resubmit with setup-required. Draft save remains possible. | Request parser, resolver errors and workflow call-site assertions. |
| Lifecycle and history | Only submit/resubmit creates a review-cycle snapshot; draft writes do not. New submissions capture policy ID/version, kind/amount, match type/role, and effective date; existing cycle snapshots are immutable and readable in history. | Workflow `submit`/`resubmit`/draft sections and migration124 trigger/history projection assertions. |
| Concurrency and idempotency | Claim transitions are row-locked and operation-receipt protected. Config edits and cycle creation share the same normalized company/branch/category/currency advisory-lock key and seed; the lock precedes policy selection/writes. | Workflow mutation wrapper and migration124 key-equality/order assertions. |
| Database safety | Policy RLS is exact-scope and grants expose reads/inserts plus a `SECURITY DEFINER` update function, not direct update/delete. The function checks actor configuration access, exact company/ID/branch/version; the write trigger preserves identity and increments version. Host and dev roles receive matching `EXECUTE` grants. | Migration124, service call site, host grant file and `start-dev-db.ps1` source assertions. |

Owner contract: #391 approved per-claim versioned/effective-dated maximums, explicit job-role match priority, exact scope/category/currency, no default cap or FX, amount equal to maximum allowed, over-limit draft still saveable, missing configuration distinct from explicit unlimited, and submit/resubmit-only snapshots without retroactive changes.

Integration note: source review confirms the service, migration, host grants, and development grants now use the same versioned update-function strategy. The source coverage remains **NOT RUN** pending the owner's testing authorization.
