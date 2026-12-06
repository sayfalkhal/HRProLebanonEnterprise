# F43 approval decision-time and reason display matrix

- Source base: `batch/B010@9cae6135fc413d27d5ca42ae8a821303ceb70dfb` (includes merged #657).
- Surface: existing manager-only approval-step detail list.
- AR/EN/FR widget cases pair the verbatim rejection reason with a localized “Reason” label and a nonnull `decided_at` with a localized “Decision time” label and exact timestamp.
- Pending step with null decision/reason/time keeps its existing localized pending label and shows no timestamp label or value.
- No API, route, permission, or approval behavior changes; no decision is inferred.
- Tests/checks: written, NOT RUN per repository policy.
