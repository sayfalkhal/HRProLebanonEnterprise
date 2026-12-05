# F45 subject assignment event integrity matrix

**Dependency:** W4 PR #531@`75a360de1355be7dbbd4ae9762a5970c4625084d`.
These source assertions are **NOT RUN** and do not claim functional acceptance.

| Invariant | Evidence in source |
|---|---|
| Direct subject insert cannot commit without event | Migration133 adds a deferred constraint trigger on subject insert; it requires a matching event with exact company, cycle, null-safe branch scope, assignment version, `subject_assigned`, subject ID, and assigned actor. Missing event raises an error at transaction commit. |
| Event itself is authenticated and versioned | Existing migration125 event guard requires exact cycle scope/version, current actor and operation ID; `subject_assigned` must reference the inserted subject and exact assignment version. |
| Event must have its operation receipt | Existing deferred receipt trigger matches company, actor/user, operation ID, employee.manage permission, response, exact branch scope, and employee.manage + employee.read_sensitive scope permissions. |
| Valid API assignment remains one transaction | `assignSubject` uses `operations.apply`, locks and version-checks the cycle, updates the version, inserts the subject, then inserts the matching event. Deferred event/receipt triggers validate the complete transaction at commit. |
| Mismatch cases | Static assertions pin mismatch predicates for missing/wrong event, scope, version, subject, actor, operation, and receipt fields. These are source assertions, not runtime database tests. |

Only source test and matrix files are added. Tests/checks/build/analyze/format/setup: **NOT RUN**.
