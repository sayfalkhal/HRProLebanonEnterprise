# F25 identity and approval source coverage

Status: **source assertions written; NOT RUN**. The owner has prohibited tests
and other checks until explicit authorization. This matrix describes the cases
covered by `employee_shift_request_access_source_test.dart`.

| Area | Regression evidence pinned | Source status |
| --- | --- | --- |
| Permission wrapper | Migration 127 retains migration 006 `SECURITY DEFINER`, fixed `search_path`, existing company-exists/non-archived condition, and `hr.assigned_permission` for every ordinary permission. Only the exact `employee.self.shift_request` permission can additionally use an active identity subject. | Covered |
| Identity subject | The subject resolves only for the actor's active company binding to an active, non-archived employee and enabled user. | Covered |
| Request identity | Request creation derives `requester_employee_id` from the database identity subject; it is not accepted as caller-provided requester identity. | Covered |
| Reasons | Self-change parser and request table require a non-empty bounded reason. Approval rejection rows require a reason as well. | Covered |
| Policy snapshot | Policy lookup uses exact branch scope, snapshots policy ID/version and ordered reviewer steps, and marks missing/inactive/empty policy incomplete (fail closed). Policy updates are version checked and branch scoped. | Covered |
| No self-approval | The database transition guard excludes both requester and swap peer identity from manager approval and requires the acting reviewer to match the assigned reviewer. Final approval requires every decision to be approved. | Covered |
| Execution | No test, formatter, analyzer, build, or database check was run for this change. | NOT RUN |

The source assertions do not claim end-to-end approval execution or schedule
application. Those flows must be source-reviewed against the final W1 handoff
before the coverage is treated as complete.
