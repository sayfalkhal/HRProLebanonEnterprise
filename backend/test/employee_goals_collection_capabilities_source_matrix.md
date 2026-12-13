# F44 collection capability selector and participant-access matrix

**Contract:** owner-approved #228 and comments #7433576282, #7433603015, and #7433604807. **Source base:** current B010@`56b0b4d5532c42db01812e7aee1afce0b64e81df`. This source-only coverage pins collection capability calculations and RLS access; team-target choice discovery is excluded while its owner decision remains open. Tests are **NOT RUN**.

| Invariant | Required source evidence | Status |
|---|---|---|
| Query selector validation | Collection query rejects unsupported and repeated filters and more than one target selector. | NOT RUN |
| Exact-scope capability selectors | `can_read` and `can_manage` are reported for an exact employee/team/branch selector whose `scope_kind` matches the target, or for `scope_kind=company` without a target. A mismatched or incomplete selector cannot produce a positive capability. | NOT RUN |
| Unfiltered collection semantics | Without selectors, `can_read` reports company-level `employee.read_sensitive`; `can_manage` stays false unless the caller explicitly supplies `scope_kind=company`. RLS may still return rows readable in narrower scopes. | NOT RUN |
| Permission separation | `can_read` requires `employee.read_sensitive`; `can_manage` requires both `employee.manage` and `employee.read_sensitive` at the same exact scope. | NOT RUN |
| Target-specific server authorization | Employee, team, branch, and company selectors resolve through their corresponding server-side access functions. | NOT RUN |
| Participant does not grant access | The goal RLS helper resolves access by goal scope and does not consult participant membership. Participant rows themselves are selected only through the same goal-scoped `employee.read_sensitive` helper. | NOT RUN |

No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
