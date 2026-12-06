# F44 goal response projection source matrix

**Source dependency:** W1 PR #607 at `5467592da8a5643b9da3fb342cc55395a740f4d7` (merged; originally based on B010@`ff197405ccc466e9d406ad3b8559c01adb435a53`). Current integrated B010: `9d1454a11812bb6321d39936e08d089b2b23470f`. Assertions target `EmployeeGoals.list`, `detail`, `history`, `_revisionDetail`, `_revisionMap`, and `_actualDetails`. Coverage is source-only and **NOT RUN**.

| Invariant | Required source evidence | Status |
|---|---|---|
| Collection projection | Goal collection summary omits the unused `effective_from` field while retaining all 12 frozen fields: `id`, `scope_kind`, `scope_id`, `owner_employee_id`, `status`, `version`, `current_revision`, `period_start`, `period_end`, `title`, `unit`, and `direction`. | NOT RUN |
| Detail projection | Outer goal detail omits `created_by`, `created_at`, and `updated_at`; internal creator ID remains available to calculate `can_review`. | NOT RUN |
| Current revision | Nested `current_revision.effective_from` remains selected and serialized. | NOT RUN |
| History timestamps | Revision history SELECT keeps `created_at` as column 15 (`row[14]`) and serializes it as `recorded_at`; event `occurred_at`, actual `submitted_at`, and review `reviewed_at` remain selected and serialized at their existing tuple positions. | NOT RUN |

No product client behavior, goal states, permissions, scoring, revision semantics, or history ordering are changed by this coverage.

No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
