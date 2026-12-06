# F46 database capacity guard source matrix

The API already checks session capacity inside a parent-session transaction. The source audit found that database registration triggers enforced employee scope and lifecycle but left direct seat-entry writes without the same capacity check. Migration142 adds database guards; source assertions are present and remain **NOT RUN**.

Base pin: `batch/B010` at `75e821ef206512192cc3fc9cbaac8098251c3c5c5`.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| Direct registration seat entry | After migration141 employee/session locks, a later registration trigger checks registered/confirmed creates and promotions against the exact session capacity. | NOT RUN |
| Session capacity reduction | Direct session capacity changes count registered/confirmed seats and reject any non-null capacity below the current active-seat count; null remains unlimited. | NOT RUN |
| Concurrent seat writes | Registration state guard obtains session `FOR UPDATE` before the capacity aggregate; API create/promotion and direct SQL therefore serialize on that parent. Capacity aggregates take no registration-row locks, avoiding a child-row wait while holding the session. | NOT RUN |
| Authorization boundary | Existing migration141 registration scope and RLS remain in force; new functions are trigger-only and revoked from PUBLIC. | NOT RUN |
| Migration boundary | Migration142 is additive and does not alter existing tables or applied migration files. | NOT RUN |
| Execution gate | Source assertions only; no test/check/build/analyze/format/setup execution. | NOT RUN |
