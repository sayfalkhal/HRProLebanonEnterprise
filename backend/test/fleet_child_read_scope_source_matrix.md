# F47 child and report read-scope source matrix

Supplemental NOT RUN source coverage for the fleet child and summary reads
identified in #360. This follow-up is limited to assignment, service-record,
expense-record, and fleet summary GETs. It uses `fleet.read` actors with exact
branch scope and does not encode the unresolved `fleet.manage` direct-SELECT
semantics or reviewer-only behavior.

| Surface | Synthetic source case | Expected scope/privacy assertion |
|---|---|---|
| Assignments | Two synthetic branch vehicles each have one active assignment to a synthetic employee in that same branch. | Branch readers see only their vehicle's assignment. A branch reader receives a generic denial for the other branch/company vehicle; employee label stays null without `employee.read_sensitive`. |
| Service records | Each branch vehicle has a completed synthetic inspection with a unique vendor/reference/note marker. | Each reader sees only its branch's record and marker; cross-branch and foreign-company requests return only generic 403/404 responses without row IDs or markers. |
| Expense records | Each branch vehicle has a synthetic expense with a unique marker and exact USD amount. | Each reader sees only its branch's record; denials reveal no IDs, marker, or amount. |
| Branch report | `fleet/reports/summary?branch_id=...` is requested by the corresponding branch reader. | Successful report contains only that branch vehicle and USD summary; other-branch vehicle and financial totals are absent. |
| Unauthorized reports | Branch readers query an unfiltered company report, the other branch, and the foreign company/branch. | Generic 403, with no vehicle IDs or amounts in the response. |
| Fixture cleanup | Synthetic child records and events are removed in reverse dependency order while only their immutable triggers are disabled inside the existing owner cleanup transaction. | Existing business records remain untouched; cleanup restores triggers on success or rollback. |

All source cases are **NOT RUN** and are not functional acceptance.
