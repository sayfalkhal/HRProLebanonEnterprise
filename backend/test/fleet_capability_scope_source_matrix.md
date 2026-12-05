# F47 fleet capability scope source matrix

Status: source regression cases are **NOT RUN**. No test, build, analyzer, or
check command was run for this source update.

Contract source: #360 comment 7437508642 and W4 PR #433 at
`2703c56fa3a0fb3510e334e4eec53ac26df0b282`.

| Requirement | Source evidence |
| --- | --- |
| Omitted `branch_id` is company scope only | `fleet_read_scope_isolation_source_test.dart`: branch-only manager gets `can_manage:false`; company manager gets `true`. |
| Explicit branch checks that exact branch | Same API case: branch manager succeeds on its assigned branch, receives `false` for another branch; company manager is checked for its owned branch. |
| Foreign company/branch does not reveal scope identifiers | Same API case checks the foreign company branch returns only `{capabilities:{can_manage:false}}`, with no vehicle identifiers or private fixture markers. |
| Duplicate `branch_id` does not choose an arbitrary scope | Same API case sends repeated branch parameters and expects generic `400 invalid_fleet_request`, without returning either branch ID. |
| Capability lookup does not load fleet rows | `fleet_capabilities_source_test.dart` statically asserts the capability implementation reads no vehicle, assignment, service, or expense rows and returns only the capability envelope. |

Fixtures use only synthetic company/branch actors and seeded private markers; the
existing cleanup removes the generated actors, memberships, role rows, vehicles,
events, and branches.
