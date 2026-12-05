# F43 authorized-subject refresh generation coverage

**Source dependency and test base:** PR #563 at
`0a92b245813f492611aabe7708e86ba786a37d90` (based on
`batch/B010@77f690399cbdacdd1d7e6f068ce60c079a7fd89f`).
The controlled-response widget case is **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Overlapping subject loads | Start a second authorized-subject load from AppBar while the initial load is pending. | NOT RUN |
| Latest response wins | Complete the newer subject response first, then complete the older response. | NOT RUN |
| Stale response ignored | The older employee list must not replace the newer authorized-subject list. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
