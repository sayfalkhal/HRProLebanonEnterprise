# F46 registration/session lifecycle source cases

Status: **source assertions authored against W1 #515@f365e419079aa2a5ff715439a5c15bcec7cc507d; NOT RUN**. The owner-approved create contract is `invited|registered`; direct `confirmed` creation remains rejected. This head includes the create/update concurrency fix; current B010 base is `30dcbc4c4759e6de5e79643cb271c42887a7d345` and migration130 is reserved for this change.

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
