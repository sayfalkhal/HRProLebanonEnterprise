# Fleet service attachment display source coverage

Contract baseline: B010 `7ab13ae46d7a85b7a828a943583c6479618338c7`.

| Scenario | Arabic | English | French | Expected result |
| --- | --- | --- | --- | --- |
| Service row has two returned attachment references | `المرفقات (2)` | `Attachments (2)` | `Pièces jointes (2)` | Show localized count in the service detail row; never render either opaque reference ID. |

Source coverage is in `fleet_management_widget_test.dart`, case `service attachment count is localized without showing opaque IDs`. Tests/checks were not run.
