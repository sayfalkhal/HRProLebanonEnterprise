# F29 employee leave scope source matrix

This source-only matrix covers implemented F29 employee leave request access
guards in `employee_leaves.dart`, `employee_leave_request.dart`, and migration
093. It does not claim end-to-end acceptance. All source assertions are
**NOT RUN**.

| Requirement | Source assertion | Status |
|---|---|---|
| Employee leave listing | GET forwards the exact company and employee IDs; the data method checks `employee.read_sensitive` for that employee, filters both IDs, and decrypts with matching employee context. | Static source test; NOT RUN. |
| Request permission and scope | Request operation is bound to `scopeEmployee` with both `employee.manage` and `employee.read_sensitive`; the employee row must match company, be unarchived, be active or suspended, and match the supplied version under `FOR UPDATE`. | Static source test; NOT RUN. |
| Overlap and status transition | Request overlap checks are limited to the same employee and pending/approved records; decision locks the exact company/employee/leave/version row and accepts only pending requests. | Static source test; NOT RUN. |
| Branch and tenant isolation | Migration 093 updates leave and history RLS to use `employee_has_access` for exact company/employee scope; sensitive read and manage are required for writes, history reads remain sensitive-gated, and append actor is bound to `hr.actor_id()`. | Static source test; NOT RUN. |

No production, API, or grant files are changed. No tests, builds, analysis,
formatting, checks, code generation, or setup have been run.
