# Fleet expense attachment display source coverage

Contract baseline: B010 `cdd66c8dcaad14cd91f85f1a2f48ea7f1242e951`.

| Scenario | Arabic | English | French | Expected result |
| --- | --- | --- | --- | --- |
| Expense row has two returned attachment references | `المرفقات (2)` | `Attachments (2)` | `Pièces jointes (2)` | Show localized count in the expense detail row; never render either opaque reference ID or the synthetic content sentinel. |
| Expense row has an empty attachment list | — | — | — | Suppress the attachment-count label in the row for all three locales. |

Source coverage is in `fleet_management_widget_test.dart`, case `expense attachment count is localized without showing opaque IDs`. Tests/checks were not run.
