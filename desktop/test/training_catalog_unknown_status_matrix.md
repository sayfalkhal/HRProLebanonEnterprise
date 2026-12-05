# F46 unknown catalog status localization matrix

**Dependency:** W2 PR #527 at `49121673593b0ca2727bcec01943d12262e13aa4`.
This standalone widget source case is **NOT RUN** and is not functional
acceptance.

| Catalog record | Unknown server status | Known status preserved | Locales |
|---|---|---|---|
| Provider | Unknown future provider status displays the generic localized unavailable label; raw server code is absent. | `active` keeps its normal localized label. | Arabic, English, French. |
| Course | Unknown future course status displays the generic localized unavailable label; raw server code is absent. | `archived` keeps its normal localized label. | Arabic, English, French. |

Test file is separate from the existing catalog widget suite and changes no
production files. Tests/checks/build/analyze/format/setup: **NOT RUN**.
