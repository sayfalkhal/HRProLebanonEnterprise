# F09 requisitions and vacancies acceptance/security matrix

Owner-approved rules: [Issue #695 comment 7476748322](https://github.com/sayfalkhal/HRProLebanonEnterprise/issues/695#issuecomment-7476748322).

Source baseline: `batch/B010@038785f5f4f0ec79fdc6c4691777e67a9c882bb0`. F09 implementation source is not present on this base. This matrix records the approved rules and source evidence needed when an implementation contract is posted. It does not invent an API, schema, lifecycle status set, exception actor beyond the owner's explicit rules, or headcount/budget formulas.

| Owner-approved requirement | Acceptance/security evidence to pin to implementation source | Status |
|---|---|---|
| Requester authorization | A department or branch manager may submit only within their currently authorized company/department/branch scope. Server-side authorization must fail closed; out-of-scope attempts reveal no protected request data and do not mutate state. | Pending F09 source; NOT RUN |
| Default approvals | The default sequence is HR management followed by senior management. Source must enforce the configured next level and prevent bypass, duplicate, or out-of-order decisions. | Pending F09 source; NOT RUN |
| Configurable approval levels | Configurable approval levels are supported only within already authorized permissions. Tests must follow the concrete configuration contract and must not infer which roles may configure it. | Pending F09 source; NOT RUN |
| Headcount exception | Exceeding the F08 staffing plan is allowed only after an explicit senior-management approval. No implicit override or capacity bypass. | Pending F09 source; NOT RUN |
| Budget exception | Exceeding budget requires a special explicit approval; it cannot be inferred from an ordinary approval or applied automatically. The authorized approver identity/permission is not specified by the owner decision and must not be guessed. | Pending F09 source; NOT RUN |
| Audit trail | Every approval, decision, rejection, and exception/override is auditable and linked to the actual actor and decision/request version as implemented. A denied or failed operation must not leave partial state or a success event. | Pending F09 source; NOT RUN |
| Company and branch isolation | All reads, writes, approval actions, and exception paths remain inside the authorized company and branch scope, with server-side permission checks and concealed denial behavior following existing project patterns. | Pending F09 source; NOT RUN |
| Capacity counting | Which quantities and requisition/application statuses count against F08 headcount, and at what lifecycle point capacity is consumed or released, remain unresolved. Do not assert an occupancy formula or point of consumption until the owner answers. | UNRESOLVED; NOT ASSUMED |
| Budget comparison | Aggregation/comparison rules, treatment of different currencies, and any FX source/date/precision remain unresolved. Do not combine currencies or convert amounts by assumption. | UNRESOLVED; NOT ASSUMED |

## Owner clarification requested

On 2026-12-07 08:54 UTC, W3 asked on Issue #695: which quantities and statuses count against F08 headcount and budget, when capacity is consumed/released across the lifecycle, and whether budget amounts remain separate by currency or use an approved FX source/date/precision. No answer is assumed here.

F09 API/schema/source-test paths will be added only after W1 posts the implementation contract and code. All future source tests are **NOT RUN**. No test, build, analysis, formatting, check, code-generation, or setup command has been run.
