# Fleet assignment return-note source coverage

Contract baseline: B010 `afaa019c7a4659b5fcc0350e973b96d6aedc6792`.

| Scenario | Arabic | English | French | Expected result |
| --- | --- | --- | --- | --- |
| Returned assignment includes a nonblank return note and a null employee label | `ملاحظة: Synthetic return condition note` | `Note: Synthetic return condition note` | `Note: Synthetic return condition note` | Show the server-returned note in the assignment history; do not show the employee UUID. |

Source coverage is in `fleet_management_widget_test.dart`, case `returned assignment note is localized without employee identifiers`. Tests/checks were not run.
