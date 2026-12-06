# F26 combined holiday snapshot source matrix

**Source dependency:** W1 PR #627 at `48fddd821f46ae0c418b9a6241b710e58da4cf3e`, based on B010@`18fcaa7944cfdc3110c472fca83be1bca738311a`. Coverage targets `readScheduleHolidaysByEmployee`, `Attendance.changePeriod`, migration 138, and runtime grants. This is source-only coverage and **NOT RUN**.

| Invariant | Required source evidence | Status |
|---|---|---|
| Equal branch + employment-type resolution | Equal `applicability` permits a `combined` result with that shared status, null scalar `rule_id` and `effective_from`, and both branch and employment-type source records. | NOT RUN |
| Different scoped results | Different branch and employment-type applicability values raise `OperationConflict` before returning a combined result. | NOT RUN |
| Direct employee precedence | A direct employee rule is resolved before the branch/type conflict and combination path and is recorded as the employee source. | NOT RUN |
| Provenance count shape | Company baseline carries 0 source records, a single branch/employee/employment-type rule carries 1, and a combined pair carries 2. The close writes the actual source-list length to `expected_rule_source_count` and inserts each source row. | NOT RUN |
| Atomic close snapshot | Close event, roster marker, holiday snapshot parent, and source rows are inserted from the same `changePeriod` transaction callback; source inserts follow their parent snapshot insert. | NOT RUN |
| Missing or inconsistent child records | Read validation compares actual child count with the declared count, checks child applicability against the parent, validates source-kind shape, and fails with `OperationConflict` for omissions, extras, or mismatches. | NOT RUN |
| Legacy NULL count | A legacy snapshot with a NULL expected count remains readable only when it has no provenance children; otherwise it fails closed. | NOT RUN |
| Database provenance constraints | Migration 138 constrains count/source kinds and parent shape, validates source rows against the parent and referenced rule, and makes source rows append-only. Runtime roles receive SELECT/INSERT without UPDATE/DELETE. | NOT RUN |

No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
