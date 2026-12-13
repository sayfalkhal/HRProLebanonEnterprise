# F44 goal history source matrix

Scope: the public goal history read path in the owner-approved F44 contract
(#228) and backend shape correction #394. This source-only matrix is **NOT
RUN** and is not functional acceptance.

| Requirement | Source assertion |
| --- | --- |
| Public history route is GET-only and goal-scoped | `employee_goals_request.dart` routes `GET /v1/companies/{company}/goals/{goal_id}/history`, rejects query parameters, and passes authenticated actor, company, and goal to `EmployeeGoals.history`. |
| Exact envelope and ordering | Response is `{history:[...]}`; entries sort by their recorded/submitted/reviewed/event timestamps. |
| Allowed history kinds | Only `revision`, `event`, and `actual` entries are emitted; there is no standalone `review` entry. |
| Review details attach to the actual | Actual projection carries `decision`, `reviewer_id`, `reviewed_at`, and decrypted `review_note`; review events carry the actual ID and decision with the authenticated actor/version/time. |
| No separate review payload is duplicated | Review data comes from the join in `_actualDetails`; the history builder emits the associated row as `kind: actual` and the review event as `kind: event`. |
| History contents require sensitive permission on the same goal | Migration 119 enables RLS on goal, revision, participant, actual, review, and event tables. Their SELECT policies call the `SECURITY DEFINER` boolean-only `employee_goal_has_access(company_id, goal_id, 'employee.read_sensitive')` helper; the helper scopes by the exact company/goal and resolves employee/team/branch/company permission without returning identifiers. PUBLIC execution is revoked. The source test pins these policies and the helper contract. |

Static source assertions are in `employee_goals_history_source_test.dart`.
Tests/build/analyze/format/check/codegen/setup remain **NOT RUN**.
