# F43 requester/subject-versus-reviewer source matrix

**Source dependency:** W1 PR migration 137, exact implementation head
`ba641fd45f9b614dd396b5b2415b87cdb65fdd62`, based on
`batch/B010@ec971daf5acfbcfb5390fb4f4d244bce5baf41b7`. This is source-only
coverage and is **NOT RUN**.

| Invariant | Source assertion |
| --- | --- |
| Subject identity is employee-bound | `travel_reviewer_is_employee_subject(company, employee, reviewer)` checks the active `employee_identity_binding` for the request's `employee_id` and reviewer user. |
| Identity transitions serialize with authorization | The helper locks the employee row `FOR UPDATE` before the active binding row `FOR SHARE`, matching employee-then-binding lock order. |
| Approval snapshot excludes a bound subject | The step guard retains its configured reviewer, pending status, revision, and submitted-by checks, then rejects a reviewer bound as the request employee subject with `P0409`. |
| Decision insert rechecks subject exclusion | The decision guard retains expected-reviewer, actual submitter, operation, pending status, revision, and approval-order checks, then rejects the active bound subject actor with `P0409`. |
| Internal helper is not directly callable | The helper is `SECURITY DEFINER` with a fixed search path, PUBLIC execution is revoked, and migration 137 grants no API-role execution. |
| Scope and API surface stay unchanged | The source dependency changes only migration 137; it adds no route, DTO, client input, or permission grant. Existing submitter exclusion remains asserted independently from the employee-subject check. |

Tests/checks/build/analyze/format/codegen/setup remain **NOT RUN**.
