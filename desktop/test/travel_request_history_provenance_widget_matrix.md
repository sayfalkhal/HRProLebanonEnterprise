# F43 manager history event provenance matrix

- Source base: `batch/B010@eff3be218b93a13f57e31fd1a4149a9b4a7ed4d4` (includes merged #646 and #647).
- Surface: existing manager-only travel request detail route.
- Event rows: AR/EN/FR widget cases pair each distinct event label with its own immutable version and `occurred_at` timestamp; timestamps remain verbatim and receive a localized `Recorded at` label.
- Retry: detail-load failure exposes the existing retry action; a successful retry restores the event history.
- Scope: no API, DTO, route, permission, actor, or event-details changes; no approvals inferred.
- Tests/checks: written, NOT RUN per repository policy.
