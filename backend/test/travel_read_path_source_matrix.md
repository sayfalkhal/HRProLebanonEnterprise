# F43 travel read-only path source coverage

**Source dependency:** PR #582 at
`33f6019fe036d2b74af608257216a4e630f7afdf` (merged to current B010 as
`0b25c3eea606868c3ff7e8d150aa1f4836ad570f`).
All source assertions are **NOT RUN**.

| Invariant | Source assertion | Status |
|---|---|---|
| Read-only subject route | `GET /travel/read-subjects` rejects selectors and query parameters. | NOT RUN |
| Exact request selector | `GET /travel/read-requests` requires exactly one valid `employee_id` query value. | NOT RUN |
| Subject response minimization | Subject rows expose only employee ID and employee number, never branch IDs. | NOT RUN |
| Read authorization | Subject discovery requires active, unarchived employees and `travel.read` plus `employee.read_sensitive` at current or stored request scope. | NOT RUN |
| Stored-scope RLS | Migration 123 pairs `travel.read` with sensitive-read access on the request's stored branch, including company scope. | NOT RUN |
| Helper hardening | The subject helper is SECURITY DEFINER with a fixed search path, revoked from PUBLIC, and executable only by the API roles. | NOT RUN |
| Stored-scope list filtering | Request rows are authorized by `travel.read` and sensitive-read access at the stored branch. | NOT RUN |
| Desktop routing | The desktop client calls only the two read routes and sends the employee selector only on the request list call. | NOT RUN |
| Scope isolation | Manager branch/list routes remain separately dispatched; the read routes expose no F42 claim-history or write route. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
