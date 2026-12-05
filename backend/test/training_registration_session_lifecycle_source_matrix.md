# F46 registration/session lifecycle source cases

Status: **source assertions from #517 are present in B010 and remain NOT RUN**. They cover W1 #515 at merged implementation head `b82335f50358af86b548443284e96db1cf9db859`; current B010 is `dd1d80eded5680d371e70dcd2baac3233214667a`. The owner-amended create contract is `invited|registered`; direct `confirmed` creation remains rejected and confirmed enrollment is reached only through the existing versioned transition. Migration130 is merged and enforces the matching session-state gate for direct writes.

| Case | Required source evidence | State |
| --- | --- | --- |
| Draft invitation | API and DB permit only an `invited` registration on a `draft` session. | Covered in source assertions |
| Scheduled create | API and DB permit the existing create statuses `invited` and `registered` on a `scheduled` session; direct `confirmed` create is rejected. | Covered in source assertions |
| Closed-session create | `cancelled` and `completed` sessions reject new registrations; invalid create statuses are rejected by API before DB mutation. | Covered in source assertions |
| Live-state transitions | `invited`, `registered`, `confirmed`, and `waitlisted` transitions require the parent session to be `scheduled` and continue to respect the existing transition allowlist. | Covered in source assertions |
| Cancellation cleanup | Existing registration cancellation remains allowed for any parent session state; no other closed-session change is enabled. | Covered in source assertions |
| Capacity | Registered creates and promotions into either seat-bearing status (`registered` or `confirmed`) continue to check capacity under the session lock. | Covered in source assertions |
| API transaction lock | Registration updates lock the exact registration before locking the exact company/session parent row with `FOR UPDATE`, matching DB trigger row order. | Covered in source assertions |
| Direct database writes | Additive migration130 trigger locks the exact parent row and enforces insert/update lifecycle rules for direct SQL writes. | Covered in source assertions |
| Duplicate create concurrency | First-time inserts for one employee/session serialize on the parent `FOR UPDATE`; after the first commits, a second plain MVCC `EXISTS` sees the row and raises 23505 before unique-index wait. If an update already holds the registration row while waiting on the parent, duplicate create detects the committed row version without locking it and raises 23505, releasing the parent for the update. | Covered in source assertions |
| Migration boundary | Migration130 adds the guard without modifying migration117; original transition and RLS policies remain present. | Covered in source assertions |
| Execution | Tests/checks/build/analyze/format/setup remain NOT RUN. | NOT RUN |

No attendance/results, history links, clock comparisons, capacity-rule changes, or permission changes are introduced. Tests/checks/build/analyze/format/setup remain NOT RUN.
