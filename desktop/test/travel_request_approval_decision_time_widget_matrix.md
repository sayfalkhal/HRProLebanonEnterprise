# F43 approval decision-time and reason display matrix

- Source base: `batch/B010@8491662a393e58f2de4cd1fe70ab9dec697c1386` (includes merged #657).
- Surface: existing manager-only approval-step detail list.
- AR/EN/FR widget cases pair the verbatim rejection reason with a localized “Reason” label and a nonnull `decided_at` with a localized “Decision time” label and exact timestamp.
- Pending step with null decision/reason/time keeps its existing localized pending label and shows no timestamp label or value.
- No API, route, permission, or approval behavior changes; no decision is inferred.
- Tests/checks: written, NOT RUN per repository policy.
