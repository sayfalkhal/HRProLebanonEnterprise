# F46 result employee-scope lock source matrix

Source-only regression coverage for the branch-move authorization race. Tests and checks remain **NOT RUN**.

Base pin: `batch/B010` at `71b723271cf851df278a970ddabaf5e7490c7c6f`.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| Result creation order | API and direct INSERT guard lock the authorized employee before the exact registration, then the parent session. New registration creation has no existing registration tuple and serializes on employee then session before insert. | NOT RUN |
| Existing result edits | API resolves result identity, then locks employee, registration, and session before updating the result. Direct UPDATE RLS calls a scoped lock helper for employee, registration, and session before PostgreSQL locks the result tuple; the trigger preserves migration140's session `FOR SHARE` check. | NOT RUN |
| Registration mutation order | Registration create/update APIs lock employee first; direct UPDATE RLS pins employee before its row, then the lifecycle trigger locks session. | NOT RUN |
| Lock-queue order | Direct result UPDATE RLS locks employee, registration, and session before the result tuple. This avoids holding a result row while waiting behind a queued session `FOR UPDATE`; API result updates use the same parent-before-result order. The session update path's capacity helper is a plain count, and course-snapshot checks use plain EXISTS reads on registrations/results, so it does not wait on those rows. | NOT RUN |
| Scope freshness | `lock_authorized_employee` uses `FOR UPDATE`, preventing branch changes until sensitive F46 writes finish. | NOT RUN |
| Lifecycle preservation | Review separation, pending-only edits, version increments, attendance/follow-up exclusivity, and event facts remain enforced. | NOT RUN |
| Testing gate | Source assertions only; no test/check/build/analyze/format/runtime execution. | NOT RUN |

