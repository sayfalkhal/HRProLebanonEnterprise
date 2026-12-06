# F46 training result audit-event presence source matrix

Base pin: `batch/B010` at `50e8cee49a958902ad0a4e89f91ac326167491de`.

| Invariant | Source evidence | Status |
| --- | --- | --- |
| API atomicity | Result creation and the shared attendance, follow-up, and review mutation path insert their event in the same transaction as the resource write. | NOT RUN |
| Version/type mapping | `last_change_kind` maps to `result_created`, `attendance_recorded`, `follow_up_changed`, or `result_reviewed`; the corresponding event must match company, result, version, type, and `last_changed_by`. | NOT RUN |
| Event cardinality | Migration117's unique `(company_id,result_id,resource_version)` index limits each result version to one event; migration145 requires that event at deferred commit. | NOT RUN |
| Direct DML | A scoped direct INSERT/UPDATE cannot commit a session-linked result version without its matching event in the same transaction. Successful fixtures insert events before their setup transaction commits; resultC's result and event writes share one `runtime.runTx`. Intentional denied writes abort. | NOT RUN |
| Legacy compatibility | The additive trigger skips a result row whose `session_id` is NULL; it does not edit or backfill prior versions. The current result schema requires a session, and no legacy migration is changed. | NOT RUN |
| Trigger safety | Source coverage pins the AFTER INSERT/UPDATE, DEFERRABLE INITIALLY DEFERRED, FOR EACH ROW binding to the SECURITY DEFINER helper, so API/DML can append the event after the result statement but before commit. The helper fixes `search_path`, is revoked from PUBLIC, and adds no table/schema alteration. | NOT RUN |
| Test restriction | Source regression coverage and fixture changes are written only. Tests, checks, build, analyze, format, and setup are NOT RUN. | NOT RUN |
