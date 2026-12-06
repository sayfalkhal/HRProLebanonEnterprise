# F26 combined holiday snapshot source matrix

**Source dependency:** W1 PR #627 implementation head `84f5fded5fbd9017b58c54c86b86dee19a6243ec` was merged to B010 at `cc9e0584a0a26ff1ea7c12d932e0aaa47ac112a7`. Current B010 base: `cc9e0584a0a26ff1ea7c12d932e0aaa47ac112a7`. Coverage targets `readScheduleHolidaysByEmployee`, `Attendance.changePeriod`, migration 138, and runtime grants. This is source-only coverage and **NOT RUN**.

| Invariant | Required source evidence | Status |
|---|---|---|
| Equal branch + employment-type resolution | Equal `applicability` permits a `combined` result with that shared status, null scalar `rule_id` and `effective_from`, and both branch and employment-type source records. | NOT RUN |
| Different scoped results | Different branch and employment-type applicability values raise `OperationConflict` before returning a combined result. | NOT RUN |
| Direct employee precedence | A direct employee rule is resolved before the branch/type conflict and combination path and is recorded as the employee source. | NOT RUN |
| Provenance count shape | Company baseline carries 0 source records, a single branch/employee/employment-type rule carries 1, and a combined pair carries 2. The close writes the actual source-list length to `expected_rule_source_count` and inserts each source row. | NOT RUN |
| Atomic close snapshot | Close event, roster marker, holiday snapshot parent, and source rows are inserted from the same `changePeriod` transaction callback; source inserts follow their parent snapshot insert. | NOT RUN |
| Missing or inconsistent child records | Read validation compares actual child count with the declared count, checks child applicability against the parent, validates source-kind shape, and fails with `OperationConflict` for omissions, extras, or mismatches. | NOT RUN |
| Single-source read defense | Read validation independently requires the one child source rule ID and effective date to equal the scalar rule ID and effective date stored on the parent snapshot. | NOT RUN |
| Legacy NULL count | A legacy snapshot with a NULL expected count remains readable only when it has no provenance children; otherwise it fails closed. | NOT RUN |
| Database provenance constraints | Migration 138 constrains count/source kinds and parent shape, validates source rows against the parent and referenced rule, and makes source rows append-only. Runtime roles receive SELECT/INSERT without UPDATE/DELETE. | NOT RUN |
| Single-source scalar identity | For non-combined snapshots, the child rule ID and effective date must match the parent's scalar rule ID and effective date. The child composite foreign key ties it to the exact company, close event, employee, and holiday parent; the referenced rule must match the child holiday and effective date. | NOT RUN |
| Latest scoped rule | For each source kind, migration 138 selects the latest rule for that exact branch, employee, or employment type at the snapshot holiday date, ordered by effective date, creation time, and ID descending. The child rule ID and date must match that selection. | NOT RUN |
| New row count versus legacy NULL | A NOT VALID check constraint preserves historical NULL counts while requiring a non-NULL expected source count on every newly inserted snapshot. | NOT RUN |

No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
