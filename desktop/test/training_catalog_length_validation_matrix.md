# F46 training catalog rune-length validation coverage

**Source dependency:** PR #592 at
`6789be2cd86ac2d99c115cf21f5ba1b674657408` (based on current B010
`64a53e43552f056b4ac888eb7ac30b4d0c57aec1`).
All boundary and localized feedback widget cases are **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Provider names | Arabic, English, and French names accept 160 Unicode runes and reject 161 with localized feedback. | NOT RUN |
| Course code | A valid ASCII 32-character code is accepted; 33 characters show localized maximum feedback. | NOT RUN |
| Course names | All three 200-rune names are accepted; 201 runes show localized feedback. | NOT RUN |
| Course descriptions | All three 4,000-rune descriptions are accepted; 4,001 runes show localized feedback. | NOT RUN |
| No invalid writes | Over-limit provider/course forms stay open and do not issue a POST. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
