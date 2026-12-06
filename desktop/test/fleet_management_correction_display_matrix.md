# Fleet correction display source matrix

Widget source: `fleet_management_widget_test.dart`, test `service and expense correction links are localized without IDs`.

| Ledger row | `corrects_record_id` | Arabic | English | French | Raw prior ID |
| --- | --- | --- | --- | --- | --- |
| Service correction | Non-empty | `تصحيح لسجل سابق` appears | `Correction of a prior record` appears | `Correction d’un dossier antérieur` appears | Hidden |
| Service ordinary row | `null` or absent | No correction marker | No correction marker | No correction marker | Hidden |
| Expense correction | Non-empty | `تصحيح لسجل سابق` appears | `Correction of a prior record` appears | `Correction d’un dossier antérieur` appears | Hidden |
| Expense ordinary row | `null` or absent | No correction marker | No correction marker | No correction marker | Hidden |

Source cases use synthetic record IDs only. Tests/checks were not run.
