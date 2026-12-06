# F44 goal creation invalid-calendar-date source coverage

Base: `batch/B010@d52d5dc05e061820f7d229381340e526e6e1675e`.
Contract: #228 comment 7433493581 requires goal period/effective dates in the frozen goal payload; the manager UI validator accepts only real `YYYY-MM-DD` dates via `_parseGoalDate`.

| Scenario | Arabic | English | French | Expected result |
| --- | --- | --- | --- | --- |
| Employee goal creation uses impossible period start `2026-02-30` | Localized date-format validation | Localized date-format validation | Localized date-format validation | Reject before `F44GoalClient.create`; no goal mutation occurs. |

Source coverage is in `f44_goal_management_widget_test.dart`, case family `impossible goal period date is blocked in {ar|en|fr}`. Tests/checks/build/analyze/format/setup were not run.
