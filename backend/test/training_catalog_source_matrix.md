# F46 Training Catalog and Sessions Source Matrix

Owner-approved scope: #236 owner decision (approved 2026-12-03). Implementation task: #362. All scenarios below are source requirements only and remain **NOT RUN**.

## Required API/database coverage

| Area | Source scenario | Expected assertion | State |
|---|---|---|---|
| Catalog | Company A provider/course/instructor | Company B cannot list, read, create against, or mutate A records | NOT RUN |
| Branch scope | Branch reader/manager vs another branch | Session and participant rows stay within authorized branch | NOT RUN |
| Roles | training.read/manage/enroll/attendance/review/export are distinct | Catalog GET requires read/manage/review; enrollment/attendance flags expose no catalog access; read cannot write; enrollment cannot alter catalog; attendance cannot approve; review cannot change outcomes; export needs explicit permission | NOT RUN |
| Session | Explicit mode, dates, branch, capacity | Invalid time range/mode/capacity rejected; no hidden mode/date/capacity defaults | NOT RUN |
| Registration | Invite/register/confirm/cancel/waitlist | Immutable identity, explicit allowed transitions, actor, monotonic version and event kind are enforced; duplicate employee/session rejected | NOT RUN |
| Capacity | Concurrent registrations at the capacity boundary | Lock/transaction prevents overbooking; waitlist is explicit and ordered only by recorded event order | NOT RUN |
| Attendance | Per-participant present/absent/excused/not-recorded | No attendance is inferred from registration or session completion | NOT RUN |
| Results | Completion/outcome/certificate/follow-up | Attendance and follow-up edits match their exact change area; reviewer is distinct from creator and last editor; sensitive result remains employee scoped | NOT RUN |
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
- Migration 117 is reserved after migrations 114–116. API route registration and least-privilege runtime/dev grants remain outstanding; shared `api.dart` and grant script ownership is coordinated with F47 before editing.
