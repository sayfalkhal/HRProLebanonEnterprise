# F46 attendance PATCH parser source matrix

Base pin: `batch/B010` at `2b11f1cf5de39b482dc40c6f9d5627ebd4b64845`.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| New result state | `not_recorded` remains available when creating a result as its initial attendance state. | NOT RUN |
| Attendance PATCH | Source coverage pins the `attendance` PATCH dispatch to `results.recordAttendance` with `_parseAttendance(fields)` evaluated before the mutation call; PATCH must record `present`, `absent`, or `excused`, and `not_recorded` is rejected at the request parser boundary before a database write. | NOT RUN |
| Error contract | The parser's `FormatException` maps to the existing invalid-training-request response. | NOT RUN |
| Database parity | Migration117's event guard already rejects an `attendance_recorded` event while the result remains `not_recorded`; the API now rejects that input explicitly rather than deferring it to database failure. | NOT RUN |
| Scope | No result creation, follow-up, review, event, permission, or persisted data behavior is changed. | NOT RUN |
| Execution gate | Source regression coverage written; tests/checks/build/analyze/format/setup are NOT RUN. | NOT RUN |
