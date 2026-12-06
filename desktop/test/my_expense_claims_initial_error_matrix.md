# F42 self-service initial list error matrix

- Source base: `batch/B010@37fba361918ed3b87cb8c9043d7c627c6c6f253a`.
- AR/EN/FR widget cases fail the initial `/my-expense-claims` read, assert the localized error and retry control, and verify the successful empty response then shows the localized empty-list state.
- The page distinguishes an unavailable collection from a successful empty collection; no pagination, identity, claim-state, or permission behavior changes.
- Tests/checks: written, NOT RUN per repository policy.
