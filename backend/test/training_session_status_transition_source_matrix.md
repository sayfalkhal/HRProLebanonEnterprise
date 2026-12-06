# F46 session status transition source matrix

Source review found that the API and request parser enforce the approved session lifecycle, but the database had only a generic version guard. The session status vocabulary has no separate archive state; `cancelled` and `completed` are terminal. The direct `hr_dev_api` grant and RLS policies allowed INSERT/UPDATE statements that could create a terminal session or reopen a cancelled/completed session while registrations and results referenced it.

Base pin: `batch/B010` at `6d64b6ca3d4fa547eed5fdc2fcc3df62d874d34e`.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| Session creation | Direct DML may create only draft/scheduled sessions, matching the API request parser. | NOT RUN |
| Session transitions | Draft may remain draft, schedule, or cancel; scheduled may remain scheduled, cancel, or complete; cancelled/completed are terminal. | NOT RUN |
| Same-status correction/reschedule | Same-status metadata edits remain allowed as in the API, while status changes out of a terminal state fail. | NOT RUN |
| Direct-DML boundary | Source assertions pin session-create WITH CHECK and session-update USING/WITH CHECK: company-level training.manage when branch_id is NULL, otherwise exact-branch training.manage. The additive guard closes only status transitions the API already rejects. | NOT RUN |
| Stored registration/result history | A cancelled/completed session cannot be reopened through direct DML, so existing enrollments/results cannot be reactivated under a new schedule. | NOT RUN |
| Migration boundary | Migration144 adds a trigger/function and does not alter existing migrations or tables. | NOT RUN |
| Execution gate | Source assertions only; tests/checks/build/analyze/format/setup remain NOT RUN. | NOT RUN |
