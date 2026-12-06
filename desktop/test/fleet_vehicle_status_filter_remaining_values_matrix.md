# Fleet vehicle status-filter remaining values

Contract baseline: B010 `d75f577d9e82ab3f69035ced74aae2bdfe6f1d15`.

The earlier #665 source case covers `maintenance` positive results and `inactive` empty results. This matrix pins the other two supported values from #360.

| Status | Arabic | English | French | Expected request/result |
| --- | --- | --- | --- | --- |
| `active` | `نشطة` | `Active` | `Actif` | Send exactly `status=active`; show the returned row with the localized status label. |
| `disposed` | `مستبعدة` | `Disposed` | `Retiré` | Send exactly `status=disposed`; show the returned row with the localized status label. |

Source coverage is in `fleet_vehicle_status_filter_remaining_values_widget_test.dart`, case `active and disposed status filters preserve exact enum values`. Tests/checks were not run.
