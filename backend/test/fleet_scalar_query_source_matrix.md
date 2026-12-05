# F47 fleet scalar query source cases

Status: **source assertions authored against W1 fleet change #509@8413422ba27ad5d4cbd45b0b12fc4f7fb0b8dc48; NOT RUN**. W1's current #509 head `557ef3b` only merges B010@`4dac700` into that unchanged source. This test-only PR is synced to B010@`4dac700` and depends on #509 merging before execution.

| Case | Required source evidence | State |
| --- | --- | --- |
| Shared scalar parser | Reads `queryParametersAll`, rejects unknown keys and any key with value count other than one, and returns one scalar per present key. | Covered in source assertions |
| Vehicle list filters | GET `/fleet/vehicles` permits only optional `branch_id` and `status`; repeated instances of either and unknown keys are rejected before service dispatch. | Covered in source assertions |
| Fleet report filters | GET `/fleet/reports/summary` permits only optional `from`, `to`, and `branch_id`; repeated instances of each and unknown keys are rejected before dispatch. | Covered in source assertions |
| Capabilities filter | GET `/fleet/capabilities` permits only optional `branch_id`; repeated or unknown keys are rejected before dispatch. | Covered in source assertions |
| Valid/omitted scalar filters | A single allowed value is forwarded as a scalar. Omitted optional values remain null and do not fail validation. | Covered in source assertions |
| Route match | Full request path must match the fleet route; trailing path data is not accepted. | Covered in source assertions |
| Execution | Tests/checks/build/analyze/format/setup remain NOT RUN. | NOT RUN |

This PR modifies only `backend/test/fleet_scalar_query_source_test.dart` and this matrix. It does not modify fleet implementation, endpoints, or query semantics.
