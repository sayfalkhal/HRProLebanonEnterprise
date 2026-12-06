# F43 historical project and cost-center references matrix

- Source base: `batch/B010@0ddcd4ae75161f399c32fcc6239c934a19f8043b` (includes merged #653 and #654).
- Surface: existing manager-only immutable travel-request revision cards.
- AR/EN/FR widget coverage: two historical revisions carry different project and cost-center IDs and each card renders only its own recorded values.
- Null suppression: a third revision with both references null shows neither reference label nor value.
- HTTP-client source coverage: detail mapping preserves two reference strings and nullable values on a revision.
- The desktop carries existing same-company IDs from the detail revision DTO; no endpoint, route, permission, policy, or decision changes.
- Tests/checks: written, NOT RUN per repository policy.
