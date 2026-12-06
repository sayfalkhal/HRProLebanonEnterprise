# F42 inactive saved cost-center source matrix

Widget source: `employee_expense_claims_widget_test.dart`, test `inactive saved cost center requires explicit active replacement or unassign in AR EN FR`.

| Case | AR | EN | FR | Contract evidence |
| --- | --- | --- | --- | --- |
| Saved center absent from active choices | Localized unavailable label and explicit-choice guidance; saved ID is not displayed | Same | Same | A historical optional center cannot silently become null while editing another field. |
| Save with no explicit choice | Localized validation; no revision request | Same | Same | Request is blocked until the user chooses an active center or explicitly unassigns. |
| Replace with active center | Sends selected active UUID | Same | Same | New draft revision uses the user's explicit active selection. |
| Explicitly unassign | Sends `cost_center_id: null` | Same | Same | Null is submitted only after selecting the localized Unassigned option. |

The source fixture uses synthetic IDs and labels. Tests/checks were written but NOT RUN under the repository policy. Base after normal sync: `batch/B010@91b775427a81db21148bb98ee12cc64f36ee6824`.
