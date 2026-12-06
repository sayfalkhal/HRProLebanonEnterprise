# F46 result employee-scope lock source matrix

Source-only regression coverage for the branch-move authorization race. Tests and checks remain **NOT RUN**.

Base pin: `batch/B010` at `3d37d6e3dbe9f27c702e3c52420c06c3bd852d41`.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| Result creation order | API and direct INSERT guard lock the authorized employee before the exact registration, then the parent session. New registration creation has no existing registration tuple and serializes on employee then session before insert. | NOT RUN |
| Existing result edits | API resolves result identity, then locks employee, registration, and session before updating the result. Direct UPDATE RLS calls a scoped lock helper for employee, registration, and session before PostgreSQL locks the result tuple; the trigger preserves migration140's session `FOR SHARE` check. | NOT RUN |
| Registration mutation order | Registration create/update APIs lock employee first; direct UPDATE RLS pins employee before its row, then the lifecycle trigger locks session. | NOT RUN |
| Lock-queue order | Direct result UPDATE RLS locks employee, registration, and session before the result tuple. This avoids holding a result row while waiting behind a queued session `FOR UPDATE`; API result updates use the same parent-before-result order. The session update path's capacity helper is a plain count, and course-snapshot checks use plain EXISTS reads on registrations/results, so it does not wait on those rows. | NOT RUN |
| Scope freshness | Source assertions pin `lock_authorized_employee`'s `FOR UPDATE` and `hr.can_access_branch` checks, post-lock employee/session comparisons in registration update, employee/session comparisons in result creation's registration scope, and employee/registration/session comparisons in result edit scopes. | NOT RUN |
| Lifecycle preservation | Review separation, pending-only edits, version increments, attendance/follow-up exclusivity, and event facts remain enforced. | NOT RUN |
| Testing gate | Source assertions only; no test/check/build/analyze/format/runtime execution. | NOT RUN |

