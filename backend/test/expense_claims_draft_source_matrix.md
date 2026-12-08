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
| Scope and authorization | Company manager with claim read/submit and employee sensitive access can list/detail/create. Submit-only creators can GET their own draft detail; a different submit-only actor receives exact generic 404 for that draft, with no claim/revision/history payload. A read-authorized actor can still GET the same detail. Branch-only actor is limited to the employee’s DB-resolved branch. | Backend source case added to `api_integration_test.dart`; migration114/API are present in the current batch base. NOT RUN. |
| Capability envelope | Branch submit-only actor can GET its authorized employee collection and receives capability booleans plus `claims: []`, including after creating a draft. Adding read scope exposes metadata for that scope. Removing all claim scopes returns 403. | Amendment from M; no client-supplied branch. |
| Create/list/detail | Create revision 1 with explicit date, decimal amount, currency, nullable category and purpose; optional project reference is opaque. Assert minimal receipt-safe create response. List contains metadata and omits purpose/amount/category/project/cost-center values. Detail returns only authorized revision values and history. | Draft may be incomplete; no defaults, receipt fields, or receipt IDs. |
| Employee version and create replay | Missing/stale employee `If-Match` returns generic 409 with no claim, receipt, or audit side effect. Same actor/key/request replays the same minimal response without a duplicate draft/revision/history/audit. Changed input under the same key conflicts without a second mutation. | Query receipt by synthetic operation UUID; assert response JSON excludes sentinel amount/category/project/purpose. |
| Revision | Current claim `If-Match` creates revision N+1 and increments claim version once; prior revision remains visible and unchanged in detail. Stale claim version conflicts and creates no receipt/audit/revision. Same operation replays; changed request with same operation conflicts. | New revision is a draft only; no submission or approval inference. |
| Withdrawal | Draft creator or currently authorized manager/proxy can append withdrawal event with current claim version. Response/audit/receipt omit reason and revision payload. Revision history remains intact. Stale version conflicts; repeated exact request replays without duplicate event. Non-draft is unavailable in this slice. | New state is `withdrawn`; no deletion or in-place revision change. |
| Sensitive response/audit/receipt privacy | Purpose and unique sentinel strings appear only in authorized detail, never in create/revision/withdraw response, `operation_receipt.response`, or audit details. Recheck read permission before replay; permission removal blocks both detail and mutation replay. | Assert `audit_event.details` contains only identifiers/state/version/revision/actor facts. |
| Append-only history | Detail shows ordered immutable revisions and append-only lifecycle history after create, revision, withdrawal. Runtime UPDATE/DELETE against revision/event records cannot modify or remove rows. | **DB table names/guard seam pending W1 source milestone**; do not guess fixture cleanup or object names. |
| Out-of-scope lifecycle | `submit`, `review`, `payments`, `reversals`, and `export` paths are not exposed; requests return route-not-found. Draft stays draft, with no payment or export record/audit. | Assert absence only; later F42 stages require separately frozen contracts. |
| Cross-company isolation | Foreign company/employee IDs cannot list, detail, mutate, replay, or infer a claim. Use generic denied/not-found behavior per route contract and assert no receipt/audit/mutation. | Synthetic second company and mismatched employee path; exact expected 403/404 follows frozen contract. |

## Stage 2 exact-scope configuration source cases

| Area | Synthetic source case and expected assertions | Status/dependency |
|---|---|---|
| No invented configuration | Initial authorized company and branch reads return no categories, currencies, or review policy; an authorized empty policy is `{policy:null,...}`. Company settings do not populate a branch result. | Added to `api_integration_test.dart`; based on #397@19698f3; NOT RUN. |
| Exact scope and capabilities | Company `expense.claim.configure` can read company and branch configuration. A branch-only configurator can read/write only its selected branch; company scope and a different branch return generic 403 without rows, config events, or operation receipts. | No branch aggregation or company-to-branch fallback. |
| Submitter configuration choices (#400) | Exact-scope `expense.claim.submit` + `employee.read_sensitive` reads active categories with localized labels and active currency codes only (`can_configure:false`, `can_read_choices:true`). Inactive and company/other-branch choices are absent. Submit-only without sensitive access is denied. Configure-only reads full scoped config, including inactive rows, but not other scopes. | Review-policy GET remains configure-only; submit/read actors receive generic 403 and RLS exposes no reviewer IDs. Internal submit/resubmit rechecks active policy/category/currency in `open_expense_claim_review_cycle` under row locks. Added to `api_integration_test.dart`; #397 at `19698f3` is integrated into current batch/B010@`d4e18f6`; NOT RUN. |
| Category config | Exact POST response `{category:{id,active,version}}` omits labels/code; same operation/body replays unchanged, changed same-key input conflicts, PATCH increments once, stale PATCH conflicts, and DELETE is unavailable. Invalid labels create no row/receipt. | No category defaults or physical delete. |
| Currency config | Exact POST/PATCH responses omit currency code; only explicit uppercase three-letter codes are accepted. Same-key replay is stable; changed-key input and stale version conflict; inactive values remain an explicit config state. | Currency PATCH uses the configured code path; lowercase input is a 400. |
| Lowercase currency is rejected without writes | Lowercase POST and PATCH both return validation errors and leave the currency version/state, config event, and operation receipt unchanged. | Synthetic `usd` attempts; NOT RUN. |
| Review policy config | Missing policy is explicit null. Create validates a nonempty unique reviewer list and returns only ID/scope/state/version; GET returns the configured ordered IDs. Replays are stable, changed same-key input conflicts, and stale versions cannot overwrite. Deactivating the policy returns to explicit null. | Exact company/branch scope only; no inserted reviewer or default policy. |
| Sensitive capability gate | A branch actor with submit/review permission but no employee sensitive-read permission has false results from the internal access helper; collection and review-queue routes deny with generic 403 before returning rows or capability data. | Source uses a synthetic employee and actor; NOT RUN. |
| Reviewer-only detail | A review-only, sensitive reader can read the submitted claim; only the assigned current step gets `can_review:true`. An unassigned reviewer is non-enumerated, sensitive-read removal yields 403, and a completed reviewer sees `can_review:false`. | Synthetic exact branch policy/reviewer; NOT RUN. |
| Configuration lock during submit | Separate controlled row-lock races deactivate the selected category, review policy, and currency while a draft submission is waiting. Each deactivation commits first; submit then returns generic 409 with no review cycle, step, submission audit, or receipt. Each config is reactivated with its next version before the next race. | The API source case directly races all three selected config rows against the same still-draft claim. Migration revalidates and locks policy/category/currency in the submission transaction. NOT RUN. |
| Sensitive helper and scope uniqueness | The exact employee access helper returns false for submit/review when the branch actor lacks `employee.read_sensitive`. Catalog assertions pin case-insensitive category uniqueness at company and branch scopes, company-only currency uniqueness, and one active policy per exact scope. | SQL source assertions against `expense_claim_workflow_employee_access` and migration 120 indexes; NOT RUN. |
| Composite review ownership keys | Schema source assertion requires cycle uniqueness on `(company_id,employee_id,claim_id,cycle)`, a step FK to that exact cycle key, step uniqueness including `step_number`, and a decision FK to that exact step key. | Queries PostgreSQL constraint metadata; NOT RUN. |
| Config event integrity | Exactly one config event exists for each successful create/update, with the authenticated actor, matching operation ID, event type, and incremented version. Invalid, denied, stale, or replayed attempts add no event. | Synthetic operation IDs are queried directly; NOT RUN. |
| Teardown | Synthetic config events are deleted before their policy/category/currency parents with the append-only trigger disabled inside the existing cleanup savepoint and restored in `finally`. | Company and branch fixtures are synthetic; the whole integration suite remains NOT RUN. |

## Execution record

- Submit-only creator/noncreator detail boundary and read-authorized detail are
  covered as source assertions in `api_integration_test.dart`; the source case
  uses synthetic users, role permissions, employee, claims, revisions, and
  events, with company cleanup under the owner-only append-only-trigger
  savepoint. It retains source provenance to W4's F42 workflow branch at
  #397@19698f3, now integrated into batch/B010 at `d4e18f6`; NOT RUN.
- Tests/build/analyze/format/check/codegen/setup: **NOT RUN**.
- Functional acceptance: **NOT CLAIMED**.
- The submitter-detail regression uses the frozen #220 boundary and W1's
  migration114 table/trigger names. This test-source-only branch is synced to
  batch/B010 at `d4e18f6`, where #397 is integrated. No production code is
  changed. NOT RUN.
