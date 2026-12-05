# F46 training catalog rune-length validation coverage

**Source dependency:** PR #592 at
`552c9a54de7c367403f5709b971c5a71d33ec2f1` (based on current B010
`14fd85383e141c65a857b6cda0ad456306c7a082`).
All boundary and localized feedback widget cases are **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Provider names | Arabic, English, and French names accept 160 Unicode runes and reject 161 with localized feedback. | NOT RUN |
| Course code | A valid ASCII 32-character code is accepted; 33 characters show localized maximum feedback. | NOT RUN |
| Course names | All three 200-rune names are accepted; 201 runes show localized feedback. | NOT RUN |
| Course descriptions | All three 4,000-rune descriptions are accepted; 4,001 runes show localized feedback. | NOT RUN |
| No invalid writes | Over-limit provider/course forms stay open and do not issue a POST. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
