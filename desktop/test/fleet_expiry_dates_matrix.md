# Fleet expiry-date source matrix

Widget source: `fleet_management_widget_test.dart`, test `vehicle expiry dates are submitted and shown in detail across locales`.

| Field | API key | Arabic input / detail label | English input / detail label | French input / detail label |
| --- | --- | --- | --- | --- |
| License expiry | `license_expires_on` | `انتهاء الترخيص (اختياري)` / `انتهاء الترخيص المسجل` | `License expiry (optional)` / `Recorded license expiry` | `Expiration du permis (facultatif)` / `Expiration du permis enregistrée` |
| Insurance expiry | `insurance_expires_on` | `انتهاء التأمين (اختياري)` / `انتهاء التأمين المسجل` | `Insurance expiry (optional)` / `Recorded insurance expiry` | `Expiration de l’assurance (facultatif)` / `Expiration de l’assurance enregistrée` |

The source case checks synthetic non-null ISO dates in the create payload and vehicle facts. Existing `create vehicle sends explicit fields and no If-Match` coverage still checks null optional expiry fields. Tests/checks were not run.
