# F08 staffing-plan backend source matrix

Contract: F08 technical contract v1.8 in issue #698 comments 7476569949, 7477048367, 7477101333, 7477608949, 7477677013, and 7477724878.
Base: batch/B010@038785f5f4f0ec79fdc6c4691777e67a9c882bb0.
Coverage: source assertions only; all cases are NOT RUN.

| Invariant | Source evidence | Status |
|---|---|---|
| No cross-branch aggregate leakage | List/detail line counts, headcount, and currency totals filter every line through department read scope. | NOT RUN |
| Line-level branch writes | Create/update resolve target department scope in the idempotent transaction; the line guard rechecks department permission and prevents department changes. | NOT RUN |
| Full-plan header scope | Period changes and archive resolve every line's manage scope; branch-only operations fail closed for empty plans, global departments, and any inaccessible department. | NOT RUN |
| Safe version-only bump | Transaction-local marker permits only version/timestamp/actor changes, with period/status/archive unchanged and an actor-managed plan line present. | NOT RUN |
| Atomic audit/version behavior | Line change, parent version bump, operation receipt, and audit-event insert share the idempotent transaction. | NOT RUN |
| Frozen validation | Period end cannot precede start; API and unconstrained DB numeric preserve scale and reject values with more than four fractional digits, negatives, or values at/above 10^16; note is trimmed, blank-to-null, and at most 1,000 Unicode code points. | NOT RUN |
| Terminal archive only | A database trigger rejects every direct plan DELETE; archive remains the only terminal state. | NOT RUN |
| Compact idempotency receipts | Create returns exactly staffing_plan_id/version; period, line, and archive mutations return the compact v1.7 receipt fields. Desktop reads detail after mutation. | NOT RUN |
| Add-line capability | Draft-plan can_create_line requires manage access to at least one active department; each submitted target is checked separately. | NOT RUN |

No tests, checks, builds, analysis, formatting, setup, or runtime verification were run.
