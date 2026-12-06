# F47 vehicle-edit source matrix

Widget source: `fleet_management_widget_test.dart`, tests `manager can update versioned vehicle and optional expiry fields in AR EN FR` and `vehicle edit affordance is hidden without manage capability`.

| Case | AR | EN | FR | Contract evidence |
| --- | --- | --- | --- | --- |
| Manager edit action | `تعديل المركبة` | `Edit vehicle` | `Modifier le véhicule` | Action is shown only when the detail view's scoped `fleetCanManage` capability is true. |
| Vehicle fields | Existing values prefill; editable fields are preserved and expiry dates update/clear | Same | Same | PATCH includes mutable fields supported by the existing allowlist. |
| Branch scope | `نطاق الفرع (ثابت)` and read-only | `Branch scope (fixed)` and read-only | `Périmètre de succursale (fixe)` and read-only | PATCH omits `branch_id`; capability checks use the stored branch scope. |
| Version and retry | Same behavior | Same | Same | `If-Match` uses current version `6`; failed retry reuses the same operation UUID. |
| Read-only user | — | No edit action | — | Test covers unavailable capability in EN. |

The fixture uses synthetic vehicle fields and dates. Tests/checks were not run.

Coverage base after normal sync: `batch/B010@7f37b75374109a00f94390910a5fbb0d9f10ce07`.
