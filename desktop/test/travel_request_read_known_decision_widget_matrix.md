# F43 known approval-decision localization coverage

**Source dependency:** PR #559 at
`fc8c9c528f7d4259976d77fd0769418a34efe3ae`, merged into B010.
**Current integrated test base:** `batch/B010@7841019ab0aacbb864662383f8e763fe9a182f92`.
The widget case is **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Known approved decision | Arabic, English, and French keep the existing localized approved label. | NOT RUN |
| Known rejected decision | Arabic, English, and French keep the existing localized rejected label. | NOT RUN |
| Raw enum value | The backend decision code is not displayed as the user-facing label. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
