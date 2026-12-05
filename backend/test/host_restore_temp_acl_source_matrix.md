# T07 restore temporary file ACL and cleanup matrix

**Dependency:** W4 PR #537@`838278f511df57bbd02b1e9ed4163e887bf85ad4`.
These source assertions are **NOT RUN**; no PowerShell/runtime tests are run.

| Invariant | Source coverage |
|---|---|
| CreateNew ownership | Temp creation uses `FileMode.CreateNew`, then tracks the path in the current attempt list. A pre-existing temp cannot be overwritten and is not recorded as owned. |
| ACL before secret bytes | Helper creates an empty file, applies the destination ACL, then opens and writes the backup/rollback bytes, flushes, and disposes. |
| Forward restore and rollback | Both call sites pass destination ACL and the attempt list through the same helper before atomically replacing the destination file. |
| Finally cleanup | A finally block enumerates only paths recorded in the attempt list, removes those existing files, and warns if cleanup fails. It does not glob or delete destination/other temp files. |

This test-only PR uses a new backend source test and matrix, separate from
W5 #536 installer tests. No production files changed. Tests/checks/build/
analyze/format/setup: **NOT RUN**.
