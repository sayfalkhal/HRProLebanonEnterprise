# F43 dual-role rejected amendment restore source matrix

**Dependency:** W4 PR #524@`424a37de96a12603f4f80a1735344a88b2dc8a16`, stacked
on #519. Source assertions are **NOT RUN** and are not functional acceptance.

| Source invariant | Coverage |
|---|---|
| Evaluate restore exception before role split | Migration132 computes `amendment_restore_ok` before checking `travel.manage`, so a reviewer who is also manager can use the same safe restoration path. |
| Exact rejection identity | Predicate requires pending approval, approved resulting status, same amendment/cancellation revision and kind/policy snapshot, and a rejected decision on the exact company/request/employee/revision by current actor and operation ID. |
| Exact prior snapshot | Restoration is true only if the immediately prior revision matches branch, destination, purpose, dates, project, cost center, amount, currency, and submitter. The existing same-revision mutation guard still rejects changed fields when the predicate is false. |
| Fail-closed mismatch cases | Wrong actor/operation, wrong revision, changed fields, or changed revision kind/policy snapshot cannot satisfy the predicate. The source assertion pins the positive allow predicate and the guard that denies changes without it; no runtime DB tests were run. |

This source-only PR is based on W4's #519 branch and changes no production
files. Tests/checks/build/analyze/format/setup: **NOT RUN**.
