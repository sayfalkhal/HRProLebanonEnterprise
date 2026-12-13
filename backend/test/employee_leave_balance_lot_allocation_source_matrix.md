# F28 expiry, lot allocation, and reset source matrix

Baseline: `batch/B010` at `a6355c172964574a4a8ad6f56e6d6af522a0246d`; approved lot decision: #342 comment `7421765628`.
Unresolved follow-up: #342 comment `7440439669` asks whether opening and positive-adjustment lots participate in reset. Until owner answers, reset is expected to fail closed when such a positive lot remains.
Coverage file: `employee_leave_balance_lot_allocation_source_test.dart`.
Execution status: **NOT RUN**. Owner authorization for tests remains required.

| Invariant | Source evidence asserted | Status |
| --- | --- | --- |
| Expiry is limited to its own source lot | Expiry query selects only accrual lots due on the lot's own `expires_on`, subtracts prior allocations effective by that date, writes `allocation_target_lot_id` to the positive source lot, and allocates only its remaining balance. Migration rechecks source policy/rule/period and expiry date. | NOT RUN |
| Carryover reset and cap use deterministic oldest-first allocations | Eligible lots are ordered by effective date then ID; the allocator consumes that ordered list using `LEAST`. Reset is restricted to accrual lots; cap uses eligible unexpired lots. Existing integration source asserts oldest lot IDs/dates and amounts for both. | NOT RUN |
| Expiring negative adjustment requires explicit exact allocations | Request accepts the optional allocations key; engine requires targets when selected expiry is `after_days`, requires target amounts to sum to the absolute adjustment, and writes allocations under the same adjustment operation. Migration prevents over-allocation. Integration source covers omitted, valid, and over-allocated requests and no-write/no-receipt failures. | NOT RUN |
| Opening/positive-adjustment reset remains fail closed pending owner choice | Positive opening/accrual/adjustment ledger rows create lots; the reset guard detects any unexpired remaining non-accrual lot and throws before eligible-lot reductions. Existing integration source checks a positive adjustment causes 409 with unchanged ledger/allocation/audit counts and no receipt. The implementation guard also covers opening lots, whose reset participation is still awaiting owner decision #342 comment `7440439669`. | NOT RUN |

F29 leave consumption remains outside this source slice.
