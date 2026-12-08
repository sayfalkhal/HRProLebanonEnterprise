# F43 travel request-list refresh generation coverage

**Source dependency:** PR #561 at `373620fca23c6edb6261129387d2505c4f9fdcda`.
Base: `batch/B010@77f690399cbdacdd1d7e6f068ce60c079a7fd89f`.
The controlled-response widget case is **NOT RUN**.

| Invariant | Scenario | Status |
|---|---|---|
| Overlapping refreshes | Select an employee, start a second request from AppBar refresh while the first remains pending. | NOT RUN |
| Latest response wins | Complete the newer request first, then complete the older response. | NOT RUN |
| Stale response ignored | The older destination must remain absent after its delayed response completes. | NOT RUN |

No tests, checks, builds, analysis, formatting, or runtime execution were performed.
