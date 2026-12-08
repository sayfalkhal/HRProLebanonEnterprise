# F28 immutable allocation date response source cases

Status: **source assertions authored against W1 #501@5878b79453e346193e393fe1cf6b3c966301ca2a, merged into B010@644d899; NOT RUN**. This coverage is based on owner-approved #499. W5 UI PR #502 consumes the metadata and renders the no-expiry label only for an explicit null expiry.

| Case | Required source evidence | State |
| --- | --- | --- |
| Automatic expiry allocations | Each nested expiry allocation keeps its exact lot ID and amount and adds `effective_on` and nullable `expires_on` selected from the same immutable source lot row. | Covered in source assertions |
| Carryover reset allocations | Automatic `carryover_expiry` entries return each actual consumed lot's dates and amount from the same company/employee/type/lot row. | Covered in source assertions |
| Balance cap allocations | Automatic `cap` entries return each actual consumed lot's dates and amount from the same scoped lot lookup. | Covered in source assertions |
| Exact lot identity | Metadata lookup is by the allocation's `lot_id` plus company, employee, and leave type; allocation order and exact amounts remain unchanged. | Covered in source assertions |
| Adjustment response | Adjustment response remains an entry/balance/version response without nested allocation detail, even when internal ledger allocation rows are written. | Covered in source assertions |
| Authorization and scope | Existing employee/company permission and branch scope gates remain on the same accrual path; no route or migration is added. Ledger/event amounts and balance calculations remain unchanged. | Covered in source assertions |
| Null expiry | Permanent lots preserve nullable `expires_on`; existing immutable lot `effective_on` is returned as stored. W5 #502's UI maps only `expires_on: null` to the no-expiry label. | Covered in backend assertions; UI covered by #502 |
| Execution | Tests/checks/build/analyze/format/setup remain NOT RUN pending owner authorization. | NOT RUN |

No new route or migration is in scope. This PR verifies the backend response map; #502 is its UI integration consumer. No eligibility, carryover, reset, cap, expiry, or adjustment allocation behavior is changed. Tests/checks/build/analyze/format/setup remain NOT RUN.
