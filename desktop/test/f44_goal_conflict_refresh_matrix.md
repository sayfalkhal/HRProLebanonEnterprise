# F44 goal conflict refresh source matrix

**Dependency:** W2 PR #535@`93771a96eba6d061d50befbc6fbc8ca2265c8171`.
These widget cases are **NOT RUN** and do not claim functional acceptance.

| Mutation outcome | Expected UI/client evidence |
|---|---|
| Versioned workflow action returns 409 | One request only; detail and history reload before the action is re-enabled; refreshed version is shown; the next permitted action uses the refreshed version and a new operation ID. |
| Manual actual returns 409 | One actual request only; detail and history reload before the form is enabled again; the refreshed version is shown; the next submission uses that version and a different operation ID. |
| Ambiguous transport failure | No state refresh is assumed; retry remains possible with the same version-bound operation ID so a committed request can replay idempotently. |

The tests use a fake `F44GoalClient` and synthetic records. No production files
are changed. Tests/checks/build/analyze/format/setup: **NOT RUN**.
