# F42 category-code update source matrix

**Dependency:** W1 PR #530@`8ebcebcdbd8a71f5fe4f78dadefdb351de4cc22d`.
These source assertions are **NOT RUN** and are not functional acceptance.

| Invariant | Source coverage |
|---|---|
| Code updates can actually change the stored value | Category update SQL sets `code=@code`; the WHERE clause matches company, ID, exact null-safe branch scope, and expected version, without comparing the desired code against the old code. |
| Version and idempotency | Update uses the frozen request data in canonical idempotency input, returns a conflict on no matching versioned row, and increments version exactly once. |
| Event and response | A successful update records the new code in the config event and retains the minimal `{category:{id,active,version}}` mutation response. |
| Database safety | Existing trigger keeps company/ID/branch immutable, checks version increment and exact configurator scope; company-only and branch-specific case-insensitive unique indexes remain enforced. |

Only new test/matrix files are added; no production files changed. Tests,
checks, build, analyze, format, and setup: **NOT RUN**.
