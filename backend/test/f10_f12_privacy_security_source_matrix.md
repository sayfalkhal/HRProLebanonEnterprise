# F10–F12 privacy and security source matrix

Owner policies: [#700 comment 7477466198](https://github.com/sayfalkhal/HRProLebanonEnterprise/issues/700#issuecomment-7477466198). M2 technical defaults: [#700 comment 7478745239](https://github.com/sayfalkhal/HRProLebanonEnterprise/issues/700#issuecomment-7478745239). Functional summaries are `docs/DEVELOPMENT_PLAN.md:71–73`. Source baseline is `batch/B010@038785f5f4f0ec79fdc6c4691777e67a9c882bb0`; no F10–F12 implementation exists on that base.

This matrix separates approved technical defaults from owner-only legal/business blockers. Existing source patterns are precedents only; they do not establish F10–F12 implementation behavior. All tests remain **NOT RUN**.

## Existing security/source precedents

| Existing source | Established pattern | Boundary |
|---|---|---|
| `backend/test/employee_leave_scope_source_test.dart`, `backend/test/employee_leave_scope_source_matrix.md`, `backend/lib/src/data/employee_leaves.dart`, migration 093 | Sensitive reads are authorized before read/decrypt; company and subject IDs are bound in the query; branch RLS scopes access; writes require explicit scoped permissions. | Employee identity/permission rules do not grant applicant access or define consent. |
| `backend/test/travel_request_stored_scope_source_test.dart`, `backend/test/travel_request_stored_scope_source_matrix.md`, `backend/lib/src/data/travel_requests.dart`, migration 123 | Reads and writes are checked against stored company/branch before child/history data; versioned mutation and actor-bound event records are guarded by RLS. | Does not define candidate or evaluator visibility. |
| `backend/test/travel_subject_reviewer_separation_source_test.dart`, `backend/test/travel_subject_reviewer_separation_source_matrix.md`, migration 137 | Assigned reviewer is distinguished from request subject and decisions are actor-bound; subject-reviewer conflict is rejected. | Does not define interviewer/evaluator permissions. |
| `backend/test/employee_shift_request_access_source_test.dart`, `backend/lib/src/data/employee_shift_requests.dart`, migrations 127–128 | Explicit scoped permissions, versioned decisions, atomic application, audit/event history. | Pattern only; does not supply offer approval policy. |
| [#103 document retention decision](https://github.com/sayfalkhal/HRProLebanonEnterprise/issues/103) | Document archive is non-destructive until a separately approved retention/destruction policy. | Candidate archive now separately approved by #700; candidate legal retention duration/destruction remains owner-gated. |

## Approved technical defaults and remaining blockers

| Area | Approved technical target and source evidence | Owner-only blocker/status |
|---|---|---|
| F10 access | Invitation-only; no public candidate discovery or account creation. Invitation secret is stored as a hash, one-use and revocable, expires after 7 days. Do not put candidate PII in token/URL. Each request checks invitation status, expiry, invited application, and company scope. Use scoped server authorization; no information leaks. | Candidate live fields and which information is collected remain owner-gated. |
| F10 consent | Store consent version, accepted timestamp and approved text reference. | Consent is mandatory, but live profile submission stays disabled until the owner approves data controller, purpose and consent text. No real candidate data or invented legal copy before approval. |
| F10 archive/retention | Archive candidate records/attachments non-destructively, revoke portal access while archived, and record an audit event. Do not purge/delete manually or automatically. Existing sensitive-read/access patterns can inform source tests once implementation exists. | Retention interval and destruction/legal-hold policy remain unapproved. |
| F11 evaluation | One evaluation per assigned evaluator/interview; integer score 0–100 and confidential notes. Permission keys: `recruitment.interview.assign`, `recruitment.interview.evaluate`, `recruitment.interview.notes.read`; grant none by default. Assigned evaluator writes; note reads are limited to that evaluator or explicit notes-read permission; candidates are always denied. | No score aggregation, weights, pass cutoffs, ranking, or default evaluator role. Any further role policy remains owner-gated. |
| F12 offer workflow | Structured salary amount/currency/expiry and management approval state are separate from legal offer document. Use `recruitment.offer.manage`, `recruitment.offer.approve`, and `recruitment.offer.respond`, with no default grants; authorize at stored company/branch and candidate/application scope; audit versioned transitions; no FX. Support internal draft/approval, accept/reject, and start-date linkage only after approved terms exist. | Salary period/basis, approval-role sequence, legally approved wording/template, signature semantics, and electronic-response policy remain owner-gated. No legal offer issue/send or signature from placeholder text. |

No F10–F12 feature source exists at the assigned base, so the approved targets above are not source assertions or proof of implementation. No source tests, checks, builds, analysis, formatting, code generation, database setup, or application verification have run.
