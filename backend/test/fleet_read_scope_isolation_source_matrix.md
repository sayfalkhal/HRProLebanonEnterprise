# F47 vehicle list, detail, and history isolation matrix

Synthetic API/DB regression source for approved #238 and #360 read boundaries.
The cases are source-only and **NOT RUN**; they are not functional acceptance.
This suite intentionally exercises only `fleet.read` scoped readers. It does
not encode the unresolved `fleet.manage` direct-SELECT semantics. Its scope is
limited to vehicle list, detail, and history routes; it does not claim coverage
for assignment, service, expense, report, or summary reads, or for history's
same-scope-read versus cross-branch-review capability split.

| Scope | Source case | Expected result |
|---|---|---|
| Same-company branches | Actor A has `fleet.read` only at branch A; actor B has it only at branch B. Unfiltered list is RLS-filtered to each actor's branch; branch A cannot query branch B with a branch filter. | Authorized list is 200 and contains only its branch's synthetic vehicle. Other-branch filtered list is generic 403 with no row ID or private values. |
| Detail | Branch A actor reads its own vehicle and attempts branch B's existing vehicle. | Own detail returns its exact target. Other-branch detail is generic 404 `{error:not_found}` without target ID, make/model, or vehicle object. |
| History | Branch A actor reads its own history and attempts branch B history. | Own event is returned. Other-branch history is generic 404 `{error:not_found}` without history/vehicle fields or branch B data. |
| Company isolation | Branch A actor requests unfiltered and branch-filtered lists plus detail/history using the existing synthetic company B and a synthetic company B vehicle ID. | Lists deny generically with 403; detail/history are generic 404. Responses do not disclose the foreign vehicle ID or private values. |
| Fixture hygiene | Only generated rows/users/roles/branches under `SYNTH_A` and `SYNTH_B`; fleet event immutable trigger is disabled only inside a cleanup savepoint and restored on success/rollback. | No existing business rows are modified. |

**Execution record:** tests/build/analyze/format/check/codegen/setup **NOT RUN**.
