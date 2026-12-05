# F42 HostClient expense limit error-code cases

Status: **test cases prepared against the owner-approved F42 limit contract on B010@793cdb3; implementation handoff pending; NOT RUN**. This PR must remain test-only and must not edit `desktop/lib/data/host_client.dart`.

| Case | Required behavior | State |
| --- | --- | --- |
| Limit exceeded | HTTP 422 with `expense_claim_limit_exceeded` retains `ApiFailure.unavailable` and the allowlisted code. | Covered in test source |
| Limit setup required | HTTP 409 with `expense_claim_limit_setup_required` retains `ApiFailure.conflict` and the allowlisted code. | Covered in test source |
| Ambiguous limit | HTTP 409 with `expense_claim_limit_ambiguous` retains `ApiFailure.conflict` and the allowlisted code. | Covered in test source |
| Unknown 422 code | HTTP 422 with an unrecognized server code retains the generic unavailable failure and exposes no code. | Covered in test source |
| Unknown 409 code | HTTP 409 with an unrecognized server code retains the generic conflict failure and exposes no code. | Covered in test source |
| Scope | Allowlist is limited to the three owner-approved F42 codes; all other client errors preserve existing generic behavior. | Covered in test source |
| Execution | Flutter tests/checks/build/analyze/format/setup remain NOT RUN. | NOT RUN |

No production code or API response behavior is changed by this test-only coverage.
