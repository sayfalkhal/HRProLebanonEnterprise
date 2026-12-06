# Fleet unknown vehicle-status fallback source coverage

Contract baseline: B010 `f7008ef4159f4182046d902c41630af81d2aeb87`.

The frozen API status enum remains `active|inactive|disposed|maintenance`; this case pins the existing generic UI fallback if a future or malformed response contains an unsupported value.

| Locale | Expected status label | Expected row behavior |
| --- | --- | --- |
| Arabic | `حالة أخرى` | Vehicle row renders; `future_status_code` is hidden. |
| English | `Other status` | Vehicle row renders; `future_status_code` is hidden. |
| French | `Autre état` | Vehicle row renders; `future_status_code` is hidden. |

Source coverage is in `fleet_vehicle_unknown_status_fallback_widget_test.dart`, case `unsupported vehicle status uses localized fallback without raw code`. Tests/checks were not run.
