# Fleet correction display source matrix

Widget sources: `fleet_management_widget_test.dart`, tests `service and expense correction links are localized without IDs` and `prior service and expense rows show they were corrected`.

| Ledger row | `corrects_record_id` | Arabic | English | French | Raw record/prior IDs |
| --- | --- | --- | --- | --- | --- |
| Service correction | Non-empty | `تصحيح لسجل سابق` appears | `Correction of a prior record` appears | `Correction d’un dossier antérieur` appears | Hidden |
| Service ordinary row | `null` or absent | No correction marker | No correction marker | No correction marker | Hidden |
| Prior service row referenced by a correction | Its ID is referenced by another row | `تم تصحيحه بسجل آخر` appears | `Corrected by another record` appears | `Corrigé par un autre dossier` appears | Hidden |
| Expense correction | Non-empty | `تصحيح لسجل سابق` appears | `Correction of a prior record` appears | `Correction d’un dossier antérieur` appears | Hidden |
| Expense ordinary row | `null` or absent | No correction marker | No correction marker | No correction marker | Hidden |
| Prior expense row referenced by a correction | Its ID is referenced by another row | `تم تصحيحه بسجل آخر` appears | `Corrected by another record` appears | `Corrigé par un autre dossier` appears | Hidden |

Source cases use synthetic record-ID sentinels for both the prior and correcting rows; neither ID is displayed. A correcting record keeps its own correction marker; its referenced prior row is also identified as corrected, consistent with #360 comment 7431772296 that only the latest uncorrected record contributes to totals. Tests/checks were not run.
