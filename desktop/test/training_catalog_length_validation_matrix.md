# F46 training catalog rune-length validation coverage

**Source dependency:** PR #592 at
`de5f1d5b279132a37a65e017c5778896453b1836` (based on B010
`0b25c3eea606868c3ff7e8d150aa1f4836ad570f`).
All boundary and localized feedback widget cases are **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Provider names | Arabic, English, and French names accept 160 Unicode runes and reject 161 with localized feedback. | NOT RUN |
| Course code | A 32-rune code is accepted; 33 runes show localized maximum feedback. | NOT RUN |
| Course names | All three 200-rune names are accepted; 201 runes show localized feedback. | NOT RUN |
| Course descriptions | All three 4,000-rune descriptions are accepted; 4,001 runes show localized feedback. | NOT RUN |
| No invalid writes | Over-limit provider/course forms stay open and do not issue a POST. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
