# F43 current-revision display matrix

- Source base: `batch/B010@0111707896d8b2aa3079f9a2e088e6dfbaff95d8` (includes merged #648).
- Surface: existing manager-only travel request detail revision cards.
- AR/EN/FR widget cases supply prior revision 1 and `current_revision` 2; only revision 2 receives the localized “Current revision” marker.
- Marker is gated solely by `revision.revision == request.currentRevision`; status, approval, route, permission, and DTO behavior are unchanged.
- Tests/checks: written, NOT RUN per repository policy.
