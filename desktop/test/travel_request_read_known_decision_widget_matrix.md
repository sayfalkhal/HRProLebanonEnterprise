# F43 known approval-decision localization coverage

**Source dependency and test base:** PR #559 at
`fc8c9c528f7d4259976d77fd0769418a34efe3ae` (based on
`batch/B010@77f690399cbdacdd1d7e6f068ce60c079a7fd89f`).
The widget case is **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Known approved decision | Arabic, English, and French keep the existing localized approved label. | NOT RUN |
| Known rejected decision | Arabic, English, and French keep the existing localized rejected label. | NOT RUN |
| Raw enum value | The backend decision code is not displayed as the user-facing label. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
