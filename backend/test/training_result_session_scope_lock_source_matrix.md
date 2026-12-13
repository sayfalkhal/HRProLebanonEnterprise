# F46 result and session scope lock source matrix

Source-only regression coverage for direct result updates racing session branch changes. Tests and checks are **NOT RUN**.

Current base pin: `batch/B010` at `f04ad1ff6cb962c042ab24787027718f7afc0107`.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| Result review scope | Additive migration140 locks the parent session `FOR SHARE` before evaluating branch-scoped `training.review` access. | NOT RUN |
| Attendance/follow-up scope | Migration140 locks the parent session `FOR SHARE` before evaluating branch-scoped `training.attendance` access. | NOT RUN |
| Concurrent session edits | Result API scope reads already use `FOR SHARE`; session updates use `FOR UPDATE`, so both API and direct result writes serialize against a branch move. | NOT RUN |
| Registration/result lock order | Registration mutations continue to lock registration before session; migration139 retains the matching direct result-insert order. | NOT RUN |
| Existing result lifecycle | Migration140 preserves existing pending/review/version/field-transition checks; migration117 remains unchanged. | NOT RUN |
| Testing gate | Source assertions only; tests/checks/build/analyze/format/runtime remain unrun. | NOT RUN |
