# Fleet empty-state source matrix

Widget source: `fleet_management_widget_test.dart`, test `empty fleet list and summary states are localized in Arabic, English, and French`.

| View | Arabic | English | French |
| --- | --- | --- | --- |
| Fleet vehicle list | `لا توجد مركبات في نطاق صلاحياتك.` | `No vehicles are available in your access scope.` | `Aucun véhicule n’est disponible dans votre périmètre d’accès.` |
| Summary costs | `لا توجد تكاليف في الفترة والنطاق المحددين.` | `No costs match this period and scope.` | `Aucun coût pour cette période et ce périmètre.` |
| Summary vehicles | `لا توجد مركبات في النطاق المحدد.` | `No vehicles in this scope.` | `Aucun véhicule dans ce périmètre.` |

The summary fixture returns empty currency and vehicle collections. Tests/checks were not run.

Coverage base after normal sync: `batch/B010@282b2a785d0aa4cd7d6694385a23cbaf320121d8`.
