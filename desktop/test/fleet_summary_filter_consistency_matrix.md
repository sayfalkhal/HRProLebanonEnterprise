# Fleet summary filter consistency source matrix

Widget source: `fleet_management_widget_test.dart`, test `summary filters stay aligned with the displayed results`.

| State | Filter input behavior | Summary output behavior |
| --- | --- | --- |
| Request pending | Date and branch filters are disabled | No prior result remains visible |
| Request complete | Filters are enabled with the submitted values | Returned per-currency result is visible for those values |
| Any filter edited | The edited value is visible | Summary/error from the previous filter set is cleared |
| Summary request failed | Filter values remain visible | Localized request error is visible until a filter is edited, then clears |

Source fixtures use synthetic dates, `LBP` totals, and a forbidden-response error. Tests/checks were not run.
