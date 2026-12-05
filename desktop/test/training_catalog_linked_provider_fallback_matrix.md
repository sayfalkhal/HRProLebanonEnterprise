# F46 linked-provider fallback source matrix

**Source dependency and test base:** PR #564 at
`7601a224e0ce1da48780938bf15bbbe9df0dd199` (based on
`batch/B010@77f690399cbdacdd1d7e6f068ce60c079a7fd89f`).
The widget case is **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Linked course fact | Course has a provider ID while the provider-list endpoint denies access. | NOT RUN |
| Localized fallback | Arabic, English, and French render the linked-provider label. | NOT RUN |
| Identifier privacy | The unreadable provider ID is not rendered. | NOT RUN |
| Known association | When provider details are readable, its localized name appears and takes precedence over the generic fallback. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
