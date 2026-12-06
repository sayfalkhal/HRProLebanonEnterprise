# F42 unknown review decision source matrix

Scope: the manager expense-claim review-cycle decision label in the frozen F42
contract (#220). This is source-only coverage for the implementation in W2 PR
#610 at `2fd708c7c869c6f0d59d8ead73217ee5407ea7ff`; the coverage branch is
stacked on that PR so its source dependency is available. This matrix is **NOT
RUN** and is not functional acceptance.

| Requirement | Source assertion |
| --- | --- |
| Known workflow decisions remain localized | Source test pins `approve` and `reject` AR/EN/FR labels in `_decisionLabel`. |
| Only null represents an unfinished step | Source test pins the null branch to the localized pending-decision labels. |
| Unknown future non-null values do not appear pending or leak raw codes | Source test pins the generic AR/EN/FR fallback and rejects pending wording and raw-value return expressions in the fallback branch. |
| Review-cycle UI uses the decision mapper | Source test pins the step subtitle call to `_decisionLabel(rawStep['decision'])`. |

Tests/checks/build/analyze/format/codegen/setup remain **NOT RUN**.
