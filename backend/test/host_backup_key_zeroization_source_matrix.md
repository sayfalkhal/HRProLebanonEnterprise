# T07 backup key zeroization source matrix

**Dependency:** W4 PR #539@`23a7ea965bf4bcd2e53d5f4a80f1caca82900b0a`.
These source assertions are **NOT RUN** and are not runtime validation.

| Failure point | Source-level guarantee pinned |
|---|---|
| Random generation | Sensitive arrays are initialized to null and the zeroizing try begins before key/IV allocation and RNG use; if generation throws, the outer finally clears initialized buffers. |
| DPAPI protect | DPAPI entropy and wrapped key are created inside that try and are cleared in finally if protection fails after either buffer exists. |
| AES initialization | AES object creation/configuration occurs inside the try; `finally` disposes it and nests buffer cleanup so cleanup still runs if disposal fails. |
| Encryption/output creation | File and crypto work occurs inside the same protected region; key and IV remain subject to unconditional finally cleanup. |
| HMAC derivation/write | The derived MAC key is also cleared after success or failure, with null checks for paths that failed before it existed. |

This seam-only matrix does not simulate exceptions or assert Windows runtime
behavior. No production files changed. Tests/checks/build/analyze/format/setup:
**NOT RUN**.
