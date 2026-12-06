# F42 self-service correction round-trip source matrix

Widget source: `my_expense_claim_correction_roundtrip_widget_test.dart`, test family `self-service {approved|rejected} correction becomes a draft before separate submit in {ar|en|fr}`.

| Claim status | AR | EN | FR | Expected lifecycle |
| --- | --- | --- | --- | --- |
| Approved | Localized correction action | Localized correction action | Localized correction action | `can_correct` exposes correction; correction appends a draft and does not submit automatically. |
| Rejected | Correction plus unchanged resubmit action | Same | Same | Both server-authorized actions remain available; correction appends a draft, then a separate explicit submit opens the next cycle. |
| Corrected draft | Draft and separate Submit labels | Same | Same | Correction uses claim version 4; separate submit uses new version 5 and an empty body. |

The source asserts the correction body shape, version headers, operation IDs, no submit before the user activates Submit, and localized status/action labels. Tests/checks were not run.

Base after normal sync: `batch/B010@cdd66c8dcaad14cd91f85f1a2f48ea7f1242e951`.
