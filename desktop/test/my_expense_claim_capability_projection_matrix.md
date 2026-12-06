# F42 self-service capability DTO projection

Source under review: `MyExpenseClaimsResult.fromJson` and `_myExpenseClaimDetail` in `lib/data/host_client.dart`. Tests are **NOT RUN**.

Current audit base: `batch/B010@a68714acbb4aa3fb3d30e72ecbf25bdcfee47c57`.

| Invariant | Scenario | Status |
|---|---|---|
| Capability allowlist | List and detail DTOs retain only known self-service capability keys. | NOT RUN |
| Capability value type | Only boolean values survive projection; malformed values fail closed and are omitted. | NOT RUN |
| Private extension fields | Unknown capability keys, including reviewer-ID payloads, are omitted from the presentation DTO. | NOT RUN |

Coverage uses synthetic IDs only. No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
