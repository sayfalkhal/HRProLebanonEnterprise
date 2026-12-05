# F42 expense-claim draft API source matrix

**Contract:** owner-frozen draft-only scope in Issue #220, comments 7422010577,
7422015984, and 7422072005; capability-envelope amendment from M. Synthetic
fixtures only. This matrix specifies the source cases; tests are **NOT RUN**.
It is not functional acceptance.

## Frozen surface

- Employee-scoped collection: `GET` and `POST`
  `/v1/companies/{company}/employees/{employee}/expense-claims`.
- Detail: `GET .../expense-claims/{claim_id}`.
- Revision: `POST .../{claim_id}/revisions`.
- Draft withdrawal: `POST .../{claim_id}/withdraw`.
- No submit, review, approval, payment, reversal, or export route in this slice.
- Manager/proxy may read scoped claims. A submit-only actor receives no claim
  collection rows and may read detail only for its own draft; it cannot
  enumerate or retrieve another submitter's draft.
- Every mutation uses authenticated actor, `If-Match`, and UUID
  `x-operation-id`. Claim/revision/history are append-only; stale or conflicting
  writes return generic 409.
- Mutation success bodies are receipt-safe identifiers/state/version facts only:
  create `{claim:{id,status:'draft',version:1,revision:1}}`, revision
  `{claim:{id,status:'draft',version,revision}}`, withdrawal
  `{claim:{id,status:'withdrawn',version,revision}}`.
- Detail alone returns sensitive revision values. List is metadata-only.
- Collection returns `{claims:[...],capabilities:{can_read,can_create_draft,
  can_revise_draft,can_withdraw_draft}}`. Submit-only scope may read the
  capability envelope but receives an empty claims array. No claim permission
  returns generic 403.

## Source regression matrix

| Area | Synthetic source case and expected assertions | Status/dependency |
|---|---|---|
| Scope and authorization | Company manager with claim read/submit and employee sensitive access can list/detail/create. Submit-only creators can GET their own draft detail; a different submit-only actor receives exact generic 404 for that draft, with no claim/revision/history payload. A read-authorized actor can still GET the same detail. Branch-only actor is limited to the employee’s DB-resolved branch. | Backend source case added to `api_integration_test.dart`; depends on W1 PR #351 migration114/API being integrated. NOT RUN. |
| Capability envelope | Branch submit-only actor can GET its authorized employee collection and receives capability booleans plus `claims: []`, including after creating a draft. Adding read scope exposes metadata for that scope. Removing all claim scopes returns 403. | Amendment from M; no client-supplied branch. |
| Create/list/detail | Create revision 1 with explicit date, decimal amount, currency, nullable category and purpose; optional project reference is opaque. Assert minimal receipt-safe create response. List contains metadata and omits purpose/amount/category/project/cost-center values. Detail returns only authorized revision values and history. | Draft may be incomplete; no defaults, receipt fields, or receipt IDs. |
| Employee version and create replay | Missing/stale employee `If-Match` returns generic 409 with no claim, receipt, or audit side effect. Same actor/key/request replays the same minimal response without a duplicate draft/revision/history/audit. Changed input under the same key conflicts without a second mutation. | Query receipt by synthetic operation UUID; assert response JSON excludes sentinel amount/category/project/purpose. |
| Revision | Current claim `If-Match` creates revision N+1 and increments claim version once; prior revision remains visible and unchanged in detail. Stale claim version conflicts and creates no receipt/audit/revision. Same operation replays; changed request with same operation conflicts. | New revision is a draft only; no submission or approval inference. |
| Withdrawal | Draft creator or currently authorized manager/proxy can append withdrawal event with current claim version. Response/audit/receipt omit reason and revision payload. Revision history remains intact. Stale version conflicts; repeated exact request replays without duplicate event. Non-draft is unavailable in this slice. | New state is `withdrawn`; no deletion or in-place revision change. |
| Sensitive response/audit/receipt privacy | Purpose and unique sentinel strings appear only in authorized detail, never in create/revision/withdraw response, `operation_receipt.response`, or audit details. Recheck read permission before replay; permission removal blocks both detail and mutation replay. | Assert `audit_event.details` contains only identifiers/state/version/revision/actor facts. |
| Append-only history | Detail shows ordered immutable revisions and append-only lifecycle history after create, revision, withdrawal. Runtime UPDATE/DELETE against revision/event records cannot modify or remove rows. | **DB table names/guard seam pending W1 source milestone**; do not guess fixture cleanup or object names. |
| Out-of-scope lifecycle | `submit`, `review`, `payments`, `reversals`, and `export` paths are not exposed; requests return route-not-found. Draft stays draft, with no payment or export record/audit. | Assert absence only; later F42 stages require separately frozen contracts. |
| Cross-company isolation | Foreign company/employee IDs cannot list, detail, mutate, replay, or infer a claim. Use generic denied/not-found behavior per route contract and assert no receipt/audit/mutation. | Synthetic second company and mismatched employee path; exact expected 403/404 follows frozen contract. |

## Execution record

- Submit-only creator/noncreator detail boundary and read-authorized detail are
  covered as source assertions in `api_integration_test.dart`; the source case
  uses synthetic users, role permissions, employee, claims, revisions, and
  events, with company cleanup under the owner-only append-only-trigger
  savepoint. It depends on #351 and remains NOT RUN.
- Tests/build/analyze/format/check/codegen/setup: **NOT RUN**.
- Functional acceptance: **NOT CLAIMED**.
- The submitter-detail regression uses the frozen #220 boundary and W1's
  migration114 table/trigger names. It is a test-source-only checkpoint based
  on `batch/B010@d52acf8`, dependent on W1 PR #351 integration. No production
  code is changed here.
