# F44 goal response projection source matrix

**Source dependency:** W1 PR #607 at `3d1c36e95ab3fbe0c41e14bc309e8219056c6e12`, based on B010@`64c8a514871dab14e8b25d8a7f8e2d6169e97a84`. Assertions target `EmployeeGoals.list`, `detail`, `history`, `_revisionDetail`, `_revisionMap`, and `_actualDetails`. Coverage is source-only and **NOT RUN**.

| Invariant | Required source evidence | Status |
|---|---|---|
| Collection projection | Goal collection summary omits the unused `effective_from` field while retaining its frozen summary fields. | NOT RUN |
| Detail projection | Outer goal detail omits `created_by`, `created_at`, and `updated_at`; internal creator ID remains available to calculate `can_review`. | NOT RUN |
| Current revision | Nested `current_revision.effective_from` remains selected and serialized. | NOT RUN |
| History timestamps | Revision `recorded_at`, event `occurred_at`, actual `submitted_at`, and review `reviewed_at` remain selected and serialized. | NOT RUN |

No product client behavior, goal states, permissions, scoring, revision semantics, or history ordering are changed by this coverage.

No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
