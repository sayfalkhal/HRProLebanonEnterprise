# F46 registration choices by session state

**Dependency:** W2 PR #518 at `c0f5203576471b71096491dfa4d5c427c8471d6e`.
The widget source cases in `training_registrations_page_widget_test.dart` are
**NOT RUN** and make no functional acceptance claim.

| Session state | Create UI | Existing registration actions |
|---|---|---|
| Draft | Only `invited` can be selected and posted. | Live changes are unavailable. |
| Scheduled | `invited` and `registered` are available. | Scheduled transitions follow the existing transition map. |
| Cancelled/completed | No create action. | Live transitions hidden; `cancelled` remains available for cleanup. |
| Unknown | No create action, with fail-closed localized hint. | Only cancellation cleanup remains available. |
| Stale after HTTP 409 | Roster reload occurs; page locks writes and offers no in-page retry. | Shows localized session/registration/capacity conflict guidance; return to sessions and reopen the roster before another write. |

Existing widget cases default to a scheduled session so their create/status
flows stay explicit under the new constructor contract. This test branch does
not edit W2 production files, W5 #516 files, backend files, or run tests/checks.
