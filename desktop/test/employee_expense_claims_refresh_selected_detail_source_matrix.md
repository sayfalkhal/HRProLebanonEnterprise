# F42 selected expense-claim detail refresh source matrix

**Source dependency:** W2 PR #617, exact product head
`d764c6e49e91633ba858280aed5d9bfba2435377`, based on
`batch/B010@4f7d0d8cd0342f9d9fed2c435649dced4afba53b`. This source-only
coverage is **NOT RUN** and is not functional acceptance.

| Invariant | Source assertion |
| --- | --- |
| Manual refresh refreshes selected content | `_refreshListAndSelection` awaits the collection reload, reads the selected claim ID afterward, and reloads that detail if one remains selected. |
| Error-banner retry follows the same recovery path | `_retrySelected` delegates to `_refreshListAndSelection`; the banner and refresh control point to those handlers. |
| Stale detail is removed when refresh is denied or the claim is missing | The detail loader clears cached detail and choice state, ends loading, and sets the localized failure before rethrowing. |
| Older detail responses cannot replace a newer selection | The detail loader checks its generation before applying a response or error. |

Tests/checks/build/analyze/format/codegen/setup remain **NOT RUN**.
