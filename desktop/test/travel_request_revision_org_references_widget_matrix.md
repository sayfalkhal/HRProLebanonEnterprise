# F43 historical project and cost-center references matrix

- Source base: `batch/B010@3019167d9930c01685dcc5f215238eb734f7e7f2` (includes merged #653, #654, and #655).
- Surface: existing manager-only immutable travel-request revision cards.
- AR/EN/FR widget coverage: two historical revisions carry different project and cost-center IDs and each card renders only its own recorded values.
- Null suppression: a third revision with both references null shows neither reference label nor value.
- HTTP-client source coverage: detail mapping preserves two reference strings and nullable values on a revision.
- The desktop carries existing same-company IDs from the detail revision DTO; no endpoint, route, permission, policy, or decision changes.
- Tests/checks: written, NOT RUN per repository policy.
