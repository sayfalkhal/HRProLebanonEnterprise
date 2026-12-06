# F47 service and expense type source matrix

**Contract source:** owner decision #360 comment `7431772296` explicitly
assigns fuel purchases to `ExpenseRecord.expense_type=fuel` and restricts
`ServiceRecord.service_type` to `maintenance|repair|inspection`. Current
implementation base: `batch/B010@8740495982241798303715f6b4f00ab692d4b1c1`.
Assertions are source-only and **NOT RUN**.

| Invariant | Source assertion |
| --- | --- |
| Service types remain exact | `FleetRequest._serviceTypes` and the service POST route permit only `maintenance`, `repair`, and `inspection`; fuel is excluded, and the shared enum parser rejects non-strings and values outside the set. |
| Fuel is an expense type | The expense POST route uses `_expenseTypes`, which includes `fuel` and `expense`; it does not accept a `service_type` field. |
| Parser/database parity | Migration116 `fleet_service_record.service_type` check matches the three service values; `fleet_expense_record.expense_type` check matches `fuel|expense`. |
| No fuel service endpoint | Service-record requests pass through only the restricted service enum before data dispatch; a fuel purchase is represented through expense type `fuel`. |

Tests/checks/build/analyze/format/codegen/setup remain **NOT RUN**.
