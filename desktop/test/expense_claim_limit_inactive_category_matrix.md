# F42 inactive category metadata and fallback labels

Status: **test cases authored against W2 implementation #511@a9d2bbe656b42ebebf4e36cb3f9adcd219274376; NOT RUN**. W2's current #511 head `eef334ead0415d0031198685b90ac1c4868595e1` only syncs B010@`8cb70df` into unchanged production source. This W3 test-only branch is synced to B010@`8cb70df`; assertions depend on #511 merging before execution.

| Case | Required behavior | State |
| --- | --- | --- |
| Client metadata | `HostExpenseClaimLimitClient.load()` retains active and inactive category rows and preserves code, localized labels, and `active=false`. | Covered in test source |
| Create options | Category choices in the create dialog include active categories only; inactive rows remain available to label existing rules. | Covered in widget test |
| Existing inactive rule | Existing rule category is displayed with its localized label and inactive suffix in AR/EN/FR. | Covered in widget tests |
| Unresolved category ID | A rule whose category is absent from the exact-scope response displays localized generic “category unavailable in this scope” text and does not expose the unresolved ID. | Covered in widget tests |
| Scope | No route, permissions, policy selection, limit mutation, or server behavior changes are in scope. | Test-only PR |
| Execution | Widget/client tests/checks/build/analyze/format/setup remain NOT RUN. | NOT RUN |

This coverage accompanies #511, whose production files are limited to `desktop/lib/data/expense_claim_limit_client.dart` and `desktop/lib/presentation/expense_claim_limits_page.dart`.
