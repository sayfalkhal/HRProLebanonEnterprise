# F43 approval decision-time display matrix

- Source base: `batch/B010@75e821ef206512192cc3fc9cbaac8098251c3c5c` (includes merged #657).
- Surface: existing manager-only approval-step detail list.
- AR/EN/FR widget cases preserve rejection reason verbatim and pair a nonnull `decided_at` with a localized “Decision time” label and exact timestamp.
- Pending step with null decision/reason/time keeps its existing localized pending label and shows no timestamp label or value.
- No API, route, permission, or approval behavior changes; no decision is inferred.
- Tests/checks: written, NOT RUN per repository policy.
