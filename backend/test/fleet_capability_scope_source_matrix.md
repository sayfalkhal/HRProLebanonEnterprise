# F47 exact-scope fleet capability source matrix

Source-only coverage plan for the exact-scope capability endpoint proposed in
#360 comment 7433963952. Contract target: `GET
/v1/companies/{company}/fleet/capabilities?branch_id={uuid}` returns only
`{capabilities:{can_manage:boolean}}`. Cases remain **NOT RUN**; this file is
not functional acceptance.

| Scope case | Synthetic source setup | Expected assertion |
|---|---|---|
| Omitted `branch_id` | Company-level fleet manager and branch-only manager in the same company. | Omission evaluates company scope only; the branch-only grant cannot make `can_manage` true by aggregation. Response contains only the capability envelope. |
| Exact authorized branch | Manager with `fleet.manage` on branch A requests branch A; a separate actor has `fleet.manage` only on branch B. | Branch A actor gets `can_manage:true` for A. A branch B grant does not authorize A; capabilities are evaluated for the exact requested branch. |
| Foreign or invalid branch | Request a branch UUID owned by another company, an unknown UUID, and a company ID outside the actor's membership. | Generic denial with no foreign branch/company identifier, capability value, or resource data disclosed. |
| No fleet-row disclosure | Seed synthetic vehicles plus assignment, service, and expense child rows containing unique IDs and markers. Query capability for company and branch scopes. | Exact envelope keys are only `capabilities` and `can_manage`; no vehicle or child IDs/markers are returned. Source review confirms the capability path checks scope authorization only and does not query vehicle/child tables. |

Fixtures are synthetic and use read/manage permissions only as specified by the
frozen route contract. Preserve the separate #360 question about base-table
`fleet.manage` SELECT semantics; this capability endpoint must not grant
`fleet.read` or change any row RLS policy.

**Execution record:** tests/build/analyze/format/check/codegen/setup **NOT RUN**.
