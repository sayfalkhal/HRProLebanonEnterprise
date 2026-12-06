# F44 actual submission and independent review integrity matrix

**Contract:** owner-approved F44 scope in #228, including manager freeze comments #7433527278 and #7433559900. **Source base:** current B010@`45a5ef3507a9b91742a89a97714be013dc9cfdbc`. The source-only assertions target `employee_goals_request.dart`, `employee_goals.dart`, and migration 119. Team-target choice discovery is outside this matrix. Tests are **NOT RUN**.

| Invariant | Required source evidence | Status |
|---|---|---|
| Manual actual request contract | Actual requests accept a positive integer `revision_version`, date and decimal strings, and exactly `source: manual`; the route passes If-Match version and operation ID. | NOT RUN |
| Revision and date binding | The mutation locks the goal and checks assigned status, expected version, exact current revision, period bounds, and the revision effective date before insert. The database trigger repeats current-revision/version/date checks under a goal row lock. | NOT RUN |
| Append-only actual identity | Submission creates a stable new actual ID and sequence, stores its revision and operation, and includes actual ID/revision version in response/event. Migration makes actual rows immutable. | NOT RUN |
| Independent exact-actual review | Review body names `actual_id`; the route passes expected version and operation ID. The database guard locks goal and actual, requires the named actual to be the latest sequence and unreviewed, checks the submitted goal version, and rejects both goal creator and actual submitter. | NOT RUN |
| Rejection and resubmission | Reject appends a review, returns the goal to assigned, and emits an event tied to the selected actual. A later submission receives a new ID/sequence; the DB guard permits a next result only after prior rejection and blocks it after an unreviewed or approved result. Actual/review rows remain append-only. | NOT RUN |
| Permanent revision freeze | API and DB revision guards reject configuration revisions once any actual exists, including after rejection. | NOT RUN |

No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
