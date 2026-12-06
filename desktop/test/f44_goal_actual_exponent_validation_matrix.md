# F44 manual actual exponent-notation source coverage

Base: `batch/B010@8491662a393e58f2de4cd1fe70ab9dec697c1386`.
Contract: #228 comment 7433493581 requires a bounded decimal string for each actual and explicitly excludes exponent notation.

| Scenario | Arabic | English | French | Expected result |
| --- | --- | --- | --- | --- |
| Manual actual value is `1e3` | Localized decimal validation | Localized decimal validation | Localized decimal validation | Reject before client mutation; no actual or operation ID is recorded. |

Source coverage is in `f44_goal_management_widget_test.dart`, case family `manual actual rejects exponent notation in {ar|en|fr}`. Tests/checks/build/analyze/format/setup were not run.
