# F46 Training Catalog and Sessions Source Matrix

Owner-approved scope: #236 owner decision (approved 2026-12-03). Implementation task: #362. All scenarios below are source requirements only and remain **NOT RUN**.

## Required API/database coverage

| Area | Source scenario | Expected assertion | State |
|---|---|---|---|
| Catalog | Company A provider/course/instructor | Company B cannot list, read, create against, or mutate A records | NOT RUN |
| Instructor API | Company- and branch-scoped catalog GET, nullable same-company provider, exact create/update fields, If-Match and operation replay | Exact `{instructors,capabilities}` and `{instructor}` envelopes; read/manage/review capabilities do not grant mutation; branch-scoped read may fetch the company-wide instructor reference list; foreign-company endpoint and provider references fail without writes/receipt; stale versions and changed-input replay conflict; created/changed events match actor and resource version; no DELETE route | NOT RUN |
| Session instructor assignment API | GET session instructors and POST an active same-company instructor reference | Exact `{instructors,capabilities}` and minimal `{assignment}` receipts; branch session read is scoped; POST requires branch/company manage, locks and advances the session version once, emits one actor/version-bound session event, duplicate/inactive target conflicts without a receipt, same-operation replay is stable, no DELETE route | NOT RUN |
| Instructor UI | Branch-only instructor access when provider metadata GET is denied | Names remain readable; provider filter and writes stay unavailable; initial loading, load error/retry and empty states are explicit | NOT RUN |
| Instructor mutation UI | Unchanged transport retry and stale-version conflict | Same draft after ambiguous failure reuses `x-operation-id`; 409 refreshes row version, preserves values and uses a fresh operation ID with the new `If-Match` | NOT RUN |
| Branch scope | Branch reader/manager vs another branch | Session and participant rows stay within authorized branch | NOT RUN |
| Roles | training.read/manage/enroll/attendance/review/export are distinct | Catalog GET requires read/manage/review; enrollment/attendance flags expose no catalog access; read cannot write; enrollment cannot alter catalog; attendance cannot approve; review cannot change outcomes; export needs explicit permission | NOT RUN |
| Session | Explicit mode, dates, branch, capacity | Invalid time range/mode/capacity rejected; no hidden mode/date/capacity defaults | NOT RUN |
| Session API | Unfiltered/branch-filtered list, exact create fields, versioned full PATCH | Exact `{sessions,capabilities}` and `{session}` envelopes; RLS limits unfiltered rows; explicit nullable branch/location/capacity; branch manager cannot create without `training.manage` | NOT RUN |
| Session lifecycle | Draft/scheduled/completed/cancelled transitions, If-Match version, operation replay | Allowed transitions advance one version; invalid jump/terminal change and stale version conflict without mutation; same operation returns original session | NOT RUN |
| Capacity privacy | Capacity reduction while active registrations exist | Parent session row is locked before scalar helper; helper permits manager/enroll in exact scope, counts registered/confirmed only, returns no employee or registration identifiers; over-capacity reduction conflicts atomically | NOT RUN |
| Session event facts | Session create/change event | Event actor matches authenticated actor; target type and resulting resource version match; wrong actor/version and duplicate event fail; event history is append-only | NOT RUN |
| Training row privacy | Registration/result RLS permission matrix | `employee.read_sensitive` alone and training permission alone cannot read participant IDs; enroll-only can obtain an authorized aggregate count without registration/result rows; branch-only list/participant access remains branch-limited | NOT RUN |
| Capability privacy | `training_can_access_any_branch(company, permission)` helper | Company or any-branch access returns only a boolean; unrelated permission returns false; helper never returns branch IDs | NOT RUN |
| Registration | Invite/register/confirm/cancel/waitlist | Immutable identity, explicit allowed transitions, actor, monotonic version and event kind are enforced; duplicate employee/session rejected | NOT RUN |
| Registration API | GET roster, POST invite/register, PATCH transition | Exact `{registrations,capabilities}`/`{registration}` envelopes and field keys; malformed or invalid initial state rejected; status replay is idempotent; stale `If-Match` conflicts | NOT RUN |
| Roster privacy | Registration read and mutation permissions | Employee sensitivity without session training scope cannot fetch roster; training scope without employee sensitivity receives no participant rows; branch scope filters roster; sensitive-read revocation blocks cached response replay before employee data is returned | NOT RUN |
| Capacity | Concurrent registrations and session capacity reduction | Session parent row is locked before capacity read; helper authorizes manager/enroll in exact company/branch scope, counts registered/confirmed, reveals no IDs, and prevents overbooking; waitlist remains explicit | NOT RUN |
| Attendance | Per-participant present/absent/excused/not-recorded | No attendance is inferred from registration or session completion | NOT RUN |
| Results | Completion/outcome/certificate/follow-up | Attendance and follow-up edits match their exact change area; reviewer is distinct from creator and last editor; sensitive result remains employee scoped | NOT RUN |
| Results API | GET, create, attendance PATCH, follow-up PATCH, review PATCH | Exact field groups/envelopes; only registered/confirmed can receive a result; encrypted payloads decrypt only for scoped readers; pending-only edits; idempotent operation replay; independent reviewer; DB-set review time; actor/version-bound events | NOT RUN |
| Results mutation UI | Unchanged transport retry and stale-version conflict for follow-up edits | Same body/version after ambiguous failure reuses operation ID; 409 refreshes version and retries the same body with a rotated ID and current `If-Match` | NOT RUN |
| Registration mutation UI | Unchanged transport retry and stale-version conflict for status transitions | Same target status after ambiguous failure reuses operation ID; 409 refreshes version and retries with a new ID and current `If-Match` | NOT RUN |
| Legacy link | Reviewed session result adds existing employee training record link | Existing record/history stays readable and unchanged; no duplicate session record | NOT RUN |
| Attachments/cost | Certificate document reference and actual expense | No document bytes; #103 only. Cost uses F42/#220, with no duplicate payment route | NOT RUN |
| Audit | Event write/read and immutability | Event actor, unique target/version, state-change kind, company/branch scope and reviewer/last-editor separation are enforced; update/delete is rejected | NOT RUN |
| Concurrency | Stale version and identical operation retry | Conflict leaves state/audit unchanged; same operation returns original receipt | NOT RUN |
| Personal view | Employee sees own results only | No employee-account binding is guessed; implement after approved #246 binding | NOT RUN |
| Localization | Provider/course/session/result UI in AR/EN/FR | All user-visible fields/errors are localized | NOT RUN |

## Implementation notes

- Preserve the existing `employee_training_record` and `employee_training_history`; no destructive migration or backfill that invents source sessions.
- A pending `training_result` records explicit attendance/outcome or follow-up input. Review is a separate actor transition; link to the legacy ledger only after approval in the same transaction.
- No legal training requirement, eligibility, automatic certificate renewal, funding, payroll effect, or currency default is inferred.
- Migration 117 and session route dispatch are present on the stacked F46 source branch. Least-privilege runtime/dev grants for the capacity and any-branch boolean helpers remain a separate F47 integration dependency. All session/database source cases above remain NOT RUN.
- Session, registration, and result HTTP route cases use synthetic users and data through the `Api` dispatcher. All such cases remain NOT RUN.
- Instructor catalog HTTP cases use integrated #374 sources and synthetic users/provider; branch read/manage/review aggregation follows #362/7433055060. Session instructor assignment HTTP cases use #377 plus manager dispatch #366/e6c7657. These cases remain NOT RUN.
- No test, build, analyze, format, codegen, or setup command was run for this source update. One accidental `git diff --check` was run during source inspection.
