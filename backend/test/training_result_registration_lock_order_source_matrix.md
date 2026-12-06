# F46 result and registration lock-order source matrix

Source-only coverage for result creation and registration transitions. Tests and checks are **NOT RUN**.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| API lock order | `TrainingResults._registrationScope` locks the exact company/registration row before locking its company/session parent. | NOT RUN |
| Registration mutation compatibility | `TrainingRegistrations.update` locks the registration row before `_lockSession`; migration130 keeps direct updates in the same order. | NOT RUN |
| Direct result-insert integrity | Additive migration139 locks the exact registration before the session, fails closed if that scoped registration is missing, then validates registered/confirmed state, employee-sensitive scope, and attendance scope. | NOT RUN |
| Existing result lifecycle | Migration139 preserves migration117 attendance/follow-up/review transition checks and immutable event behavior; migration117 is unchanged. | NOT RUN |
| Testing gate | Source cases are added only; tests/checks/build/analyze/format/runtime remain unrun. | NOT RUN |

This change does not alter result fields, report behavior, aggregate scope, timezone, attended duration, or history linkage.
