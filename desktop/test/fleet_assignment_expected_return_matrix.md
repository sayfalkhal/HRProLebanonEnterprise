# Fleet assignment expected-return display source coverage

Contract baseline: B010 `50e8cee49a958902ad0a4e89f91ac326167491de`.
Frozen Assignment schema: #360 comment 7431430360 includes nullable `expected_return_on`.

| Scenario | Arabic | English | French | Expected result |
| --- | --- | --- | --- | --- |
| Assignment detail has expected return date `2026-12-10` | `الإرجاع المتوقع: 2026-12-10` | `Expected return: 2026-12-10` | `Retour prévu: 2026-12-10` | Show the existing date fact in assignment detail; do not expose employee UUID. |

Source coverage is in `fleet_management_widget_test.dart`, case `expected assignment return date is localized in the detail facts`. Tests/checks were not run.
