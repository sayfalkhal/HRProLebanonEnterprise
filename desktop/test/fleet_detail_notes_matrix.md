# Fleet detail note source matrix

Widget source: `fleet_management_widget_test.dart`, tests `service and expense notes render in vehicle detail locales` and `empty vehicle history is localized in Arabic, English, and French`.

| Detail tab | Note | Arabic | English | French | Broader vehicle list |
| --- | --- | --- | --- | --- | --- |
| Service | Non-empty note | `ملاحظة:` label and note visible | `Note:` label and note visible | `Note:` label and note visible | Hidden |
| Vehicle expenses | Non-empty note | `ملاحظة:` label and note visible | `Note:` label and note visible | `Note:` label and note visible | Hidden |

Source fixture uses synthetic note text. Tests/checks were not run.

| Detail tab | State | Arabic | English | French |
| --- | --- | --- | --- | --- |
| Vehicle audit history | Empty response | `سجل تدقيق المركبة` / `لا يوجد سجل تدقيق للمركبة.` | `Vehicle audit history` / `No vehicle history recorded.` | `Historique d’audit du véhicule` / `Aucun historique du véhicule.` |

Source fixtures use synthetic data. Tests/checks were not run.

Coverage base after normal sync: `batch/B010@3d37d6e3dbe9f27c702e3c52420c06c3bd852d41`.
