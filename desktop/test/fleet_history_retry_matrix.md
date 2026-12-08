# Fleet history retry source matrix

Widget source: `fleet_management_widget_test.dart`, test `summary history can retry after a transient read error`.

| Locale | Read-error message | Retry label | Successful event title |
| --- | --- | --- | --- |
| Arabic | Localized | `إعادة المحاولة` | `مركبة · حُدّث` |
| English | Localized | `Retry` | `Vehicle · Updated` |
| French | Localized | `Réessayer` | `Véhicule · Mis à jour` |

| State | UI | Next action |
| --- | --- | --- |
| First history read fails | Localized error and retry action are visible | Retry sends a second read for the same vehicle |
| Retry is pending | Loading indicator replaces the error state | Repeated retry action is unavailable |
| Retry succeeds | History event renders; raw resource, details, and actor IDs remain hidden | Dialog remains closable |

Each locale uses a synthetic 503 followed by a held successful history response, asserting the localized error/action, pending spinner, absence of a second retry action, and safe history rendering. Tests/checks were not run.
