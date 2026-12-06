# F47 vehicle status filter traceability

Baseline: `batch/B010@2b11f1cf5de39b482dc40c6f9d5627ebd4b64845`.

| Layer | Evidence | Contract/result |
| --- | --- | --- |
| Owner scope | [#238 approved F47 decision](https://github.com/sayfalkhal/HRProLebanonEnterprise/issues/238#issuecomment-7375462094) | Vehicle inventory includes the vehicle status and preserves company/branch authorization. No client policy is inferred. |
| Frozen API | [#360 frozen contract](https://github.com/sayfalkhal/HRProLebanonEnterprise/issues/360#issuecomment-7431430360) | `GET /vehicles` accepts optional exact `status`; supported statuses are `active`, `inactive`, `disposed`, and `maintenance`. |
| Backend validation | `backend/lib/src/infrastructure/fleet_request.dart:20,64` | `_vehicleStatuses` is the four-value allowlist; an unsupported supplied status is rejected. |
| Data client | `desktop/lib/data/host_client.dart:1897-1914` | `fleetVehicles` forwards optional `status` and `branch_id` query parameters. The inventory page does not supply a branch ID. |
| Desktop filter | `desktop/lib/presentation/fleet_management.dart:217,342-346,662-695` | All-status is the local empty-string option mapped to omitted `status`; selecting one of the four exact values reloads from the server. The list displays only server-returned rows. |
| Merged source coverage | `desktop/test/fleet_management_widget_test.dart`, test `vehicle status filter sends only the selected supported status in AR EN FR` | Covers no-query initial/all view, localized `maintenance` results, localized empty `inactive` results, query values, and clearing the filter without adding `branch_id`. |
| Remaining status coverage | [PR #682](https://github.com/sayfalkhal/HRProLebanonEnterprise/pull/682), test `active and disposed status filters preserve exact enum values` | Adds `active` and `disposed` exact-query and localized row-label cases in Arabic, English, and French. W3 cleared the source at `955c47f`; the PR was then normally synced to current B010 and its exact-head re-review is pending. |

This map records implementation traceability only. Tests/checks were not run.
