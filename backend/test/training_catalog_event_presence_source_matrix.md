# F46 catalog/session/registration audit-event presence matrix

Base pin: `batch/B010` at `8491662a393e58f2de4cd1fe70ab9dec697c1386`.

| Resource | `last_change_kind` → event | Identity/version/actor binding | Status |
| --- | --- | --- | --- |
| Provider | `created` → `provider_created`; `changed` → `provider_changed` | `(company_id,id,version,last_changed_by)` → `(company_id,provider_id,resource_version,actor_id)` | NOT RUN |
| Instructor | `created` → `instructor_created`; `changed` → `instructor_changed` | `(company_id,id,version,last_changed_by)` → `(company_id,instructor_id,resource_version,actor_id)` | NOT RUN |
| Course | `created` → `course_created`; `changed` → `course_changed` | `(company_id,id,version,last_changed_by)` → `(company_id,course_id,resource_version,actor_id)` | NOT RUN |
| Session | `created` → `session_created`; `changed` → `session_changed` | `(company_id,id,version,last_changed_by)` → `(company_id,session_id,resource_version,actor_id)` | NOT RUN |
| Registration | `invited` → `registration_invited`; `created` → `registration_created`; `changed` → `registration_changed` | `(company_id,id,version,last_changed_by)` → `(company_id,registration_id,resource_version,actor_id)` | NOT RUN |

Migration117 defines all five resource-version mappings and partial unique event indexes on `(company_id, target_id, resource_version)` where the target ID is non-null. Migration146 adds one deferred row trigger per resource, requiring its matching event before transaction commit; the partial unique indexes prevent more than one event for a resource version. Source assertions pin each index's exact columns/predicate and each API mutation's `mutate(tx)` operation boundary, which contains the event write. This closes the scoped direct-DML path that previously allowed a resource write without an event. Migration129's course-type update continues to use the same `course_changed` event at the incremented version.

Direct fixture inserts and successful direct updates now append matching events before commit. The versioned catalog entities have required company/id/version/actor fields, so no nullable legacy entity case needs to be skipped. `training_session_instructor` is not covered: it is a join table without a resource version or matching training-event target column.

Only migration146 is added; already-applied migrations remain unchanged. Source assertions are written and tests/build/analyze/format/setup remain NOT RUN. One accidental `git diff --check` was run while reviewing the patch; it produced no output and did not execute tests or alter files.
