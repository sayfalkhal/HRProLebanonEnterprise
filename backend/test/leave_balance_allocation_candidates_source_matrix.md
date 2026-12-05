# F28 allocation-candidate source coverage

Source-only coverage for the frozen allocation-candidate read contract on
#409. **NOT RUN**: no tests, builds, analyses, or checks were executed.

| Contract | Source assertion | Status |
|---|---|---|
| Exact GET query and response shape | Requires exactly one `leave_type` and `effective_on`; checks the exact `{candidates,ledger_version}` envelope and exact opaque candidate keys. Candidates sort by `effective_on`, then `lot_id`; a same-date pair asserts the deterministic lot-ID tie-break. | `api_integration_test.dart`; NOT RUN. |
| As-of candidate amounts and version | Creates two accrual lots, then an allocation effective on a later date. A query before that reduction keeps the original availability, while a query on the reduction date reflects it; both return the current serialized ledger version. | Synthetic policy, service history, accrual, and adjustment; NOT RUN. |
| Expiry rule gate | A resolved `after_days` rule returns only eligible positive lots. A resolved `expiry:none` rule returns generic `employee_conflict`; no matching policy returns `leave_balance_unresolved`. | API response assertions; NOT RUN. |
| Employee scope and privacy | A branch actor with `employee.manage` and `employee.read_sensitive` reads an in-scope employee; a different branch employee and the same actor after sensitive permission removal get generic 403 without candidate IDs. | Synthetic branches, employee and actor; NOT RUN. |
| Active employee guard | Unarchived suspended and terminated employees are denied candidate GET and adjustment with generic `employee_conflict`. For the suspended employee, replaying a previously successful adjustment operation is denied before the cached receipt is returned. | Snapshots compare ledger rows/version, lot allocations, adjustment audit rows, and operation receipts before/after denial; NOT RUN. |

