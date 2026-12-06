# F43 current-revision display matrix

- Source base: `batch/B010@86ab506d3c4892063e1d334216652dc225a31772` (includes merged #648 and #649).
- Surface: existing manager-only travel request detail revision cards.
- AR/EN/FR widget cases supply prior revision 1 and `current_revision` 2; only revision 2 receives the localized “Current revision” marker.
- Marker is gated solely by `revision.revision == request.currentRevision`; status, approval, route, permission, and DTO behavior are unchanged.
- Tests/checks: written, NOT RUN per repository policy.
