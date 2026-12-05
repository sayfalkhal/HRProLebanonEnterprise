# F47 fleet capability scope source matrix

Status: source regression cases are **NOT RUN**. No test, build, analyzer, or
check command was run for this source update. This is not functional acceptance.

Contract source: #360 comment 7437508642 and W4 PR #433 at
`2703c56fa3a0fb3510e334e4eec53ac26df0b282`.

Endpoint: `GET /v1/companies/{company}/fleet/capabilities` with optional
`branch_id`, returning exactly `{capabilities:{can_manage:boolean}}`.

| Requirement | Synthetic source case | Expected assertion |
| --- | --- | --- |
| Omitted `branch_id` means company scope | Company-level manager and branch-only manager in the same company. | Branch-only manager receives `can_manage:false`; company manager receives `true`. No branch grant is aggregated. |
| Explicit branch checks exact scope | Branch manager A requests A and B; company manager requests A. | A manager receives true for A and false for B. Company manager can manage its owned A branch. |
| Foreign company/branch does not enumerate scope | Company manager requests a foreign branch under either company path and an unrelated company without a branch. | Response is the same false-only capability envelope; no foreign ID or resource data is returned. |
| Duplicate `branch_id` does not choose a scope | Request contains two distinct `branch_id` query values. | Generic `400 invalid_fleet_request`; neither branch ID is reflected. |
| Capability lookup reads no fleet rows | Existing static source test inspects the capability implementation. | No vehicle, assignment, service, or expense rows are queried; response contains only the capability envelope. |

The API regression is in `fleet_read_scope_isolation_source_test.dart`; W4's
static path assertions are in `fleet_capabilities_source_test.dart`. Fixtures
use synthetic companies, branches, actors, and private vehicle markers, with
cleanup for generated actors, memberships, roles, vehicles, events, and branches.

The separate #360 question about base-table `fleet.manage` SELECT semantics is
outside this endpoint and remains untouched. Tests/build/analyze/format/check/
codegen/setup remain **NOT RUN**.
