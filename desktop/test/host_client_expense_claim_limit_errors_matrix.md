# F42 HostClient expense limit error-code cases

Status: **test cases bound to W2 implementation PR #508@246d7b78cca23bc49f74943a23c6649060811bbf and owner-approved F42 limit contract on B010@793cdb3; NOT RUN**. This PR remains test-only and does not edit `desktop/lib/data/host_client.dart`.

| Case | Required behavior | State |
| --- | --- | --- |
| Limit exceeded | HTTP 422 with `expense_claim_limit_exceeded` retains `ApiFailure.unavailable` and the allowlisted code. | Covered in test source |
| Limit setup required | HTTP 409 with `expense_claim_limit_setup_required` retains `ApiFailure.conflict` and the allowlisted code. | Covered in test source |
| Ambiguous limit | HTTP 409 with `expense_claim_limit_ambiguous` retains `ApiFailure.conflict` and the allowlisted code. | Covered in test source |
| Resubmit route | A recognized code remains allowlisted for `/expense-claims/{id}/resubmit` as well as submit. | Covered in test source |
| Unknown 422 code | HTTP 422 on a claim transition with an unrecognized server code retains generic `ApiFailure.unavailable` and exposes no code. | Covered in test source |
| Unknown 409 code | HTTP 409 on a claim transition with an unrecognized server code retains generic `ApiFailure.conflict` and exposes no code. | Covered in test source |
| Route scope | An allowlisted code on an unrelated 422 route remains generic and exposes no code; unrelated 409 routes retain their prior generic conflict/code behavior. | Covered in test source |
| Scope | Allowlist applies only to the three owner-approved codes on expense claim submit/resubmit transitions; other 409 paths keep existing code retention. | Covered in test source |
| Execution | Flutter tests/checks/build/analyze/format/setup remain NOT RUN. | NOT RUN |

This test-only PR depends on #508 for the HostClient allowlist implementation. No production code or API response behavior is changed here.
