# Fleet vehicle status filter source coverage

Contract baseline: B010 `3a098e4862b0fb45b50d1d6a1eeac4f57f740d9c`.

| Scenario | Arabic | English | French | Expected request/result |
| --- | --- | --- | --- | --- |
| Initial all-status view | `كل الحالات` | `All statuses` | `Tous les statuts` | Omits `status`; renders all rows returned by the server. |
| Filter by a supported status | `صيانة` | `Maintenance` | `Entretien` | Sends only `status=maintenance`; renders only returned maintenance rows. |
| Filter with no matching rows | `غير نشطة` | `Inactive` | `Inactif` | Sends only `status=inactive`; renders the localized no-match message in each locale. |
| Return to all statuses | `كل الحالات` | `All statuses` | `Tous les statuts` | Omits `status` again and renders all server-returned rows. |
| Query scope | — | — | — | Does not add `branch_id`; branch visibility remains enforced by the existing server/API scope. |

The source test is `fleet_management_widget_test.dart`, case `vehicle status filter sends only the selected supported status in AR EN FR`. Tests/checks were not run.
