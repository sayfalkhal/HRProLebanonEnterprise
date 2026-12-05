# F43 authorized-subject refresh generation coverage

**Source dependency:** PR #563 merged as
`a1f1d083b1d15c82732756e04216215a98b3f40b` (source head
`4dd7a87f482a1425d34137f16294d947d206cc7a`).
**Test base:** `batch/B010@d67f9a39fa7dad30ecc468f157da6c9fccc43622`.
The controlled-response widget case is **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Overlapping subject loads | Start a second authorized-subject load from AppBar while the initial load is pending. | NOT RUN |
| Latest response wins | Complete the newer subject response first, then complete the older response. | NOT RUN |
| Stale response ignored | The older employee list must not replace the newer authorized-subject list. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
