# F47 service and expense type source matrix

**Contract source:** owner decision #360 comment `7431772296` explicitly
assigns fuel purchases to `ExpenseRecord.expense_type=fuel` and restricts
`ServiceRecord.service_type` to `maintenance|repair|inspection`. Current
Original parser/DB audit base: `batch/B010@8740495982241798303715f6b4f00ab692d4b1c1`.
Current coverage base: `batch/B010@c7d6143c7f1570c69388185a5027bb40da46a4f7`.
Assertions are source-only and **NOT RUN**.

| Invariant | Source assertion |
| --- | --- |
| Service types remain exact | The test extracts and asserts set equality for `FleetRequest._serviceTypes` as exactly `maintenance`, `repair`, and `inspection`; the service POST route uses that set, and the shared enum parser rejects non-strings and values outside it. |
| Fuel is an expense type | The test asserts `_expenseTypes` equals exactly `fuel` and `expense`; the expense POST route uses that set and does not accept a `service_type` field. |
| Parser/database parity | Migration116 `fleet_service_record.service_type` check matches the three service values; `fleet_expense_record.expense_type` check matches `fuel|expense`. |
| No fuel service endpoint | Service-record requests pass through only the restricted service enum before data dispatch; a fuel purchase is represented through expense type `fuel`. |

Tests/checks/build/analyze/format/codegen/setup remain **NOT RUN**.
