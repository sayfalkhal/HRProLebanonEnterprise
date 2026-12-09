# ZKTeco integration boundary

## Status and evidence

- Model configuration: `OWNER-CONFIRMED / RUNTIME UNVERIFIED` (Luna 6 High). Runtime metadata is unavailable in this session; this records the owner's confirmation without claiming technical verification.
- This document describes compatibility with the attendance inventory and import capabilities already present in main. It does not claim a ZKTeco device adapter, live device communication, a vendor SDK, or a bridge has been implemented.
- The available repository requirements identify ZKTeco as a device family and say that a separate 32-bit bridge may be needed for SDKs that require it. The repository does not establish an SDK license, supported device model/firmware, authorized physical test unit, vendor protocol, or bridge contract.
- Existing behavior is described in [attendance device inventory](attendance-device-inventory.md), [attendance core](attendance-core.md), and the F22 section of [requirements](requirements.md).

## Existing application contract

The existing company-scoped device import endpoint is:

```http
POST /v1/companies/{company}/attendance/devices/{device}/import
```

It accepts `format` as `csv` or `excel` and a non-empty `records` array of at most 500 entries. Each entry contains `external_user_code`, `occurred_at`, `direction`, and optional `source_key`. The desktop import client sends this shape to the backend. This contract imports already-exported attendance data; it is not a device communication protocol and does not define a ZKTeco wire format or SDK call.

The existing import path resolves the selected device and the latest employee mapping for an external user code, retains unmatched codes for later review, associates movements with the selected device, handles source-key idempotency and duplicate movements, encrypts sensitive code values, and audits import results. Preserve these existing company and permission boundaries and append-only event semantics. Do not add a parallel ZKTeco-specific attendance route or bypass the current import path.

## Internal integration seam

W1's implemented internal interface is `DeviceAttendanceReader.readRecords()` with `ZktecoConnector.readAndNormalize()` as the normalization entry point. This is an in-process seam that feeds the existing attendance importer; it is not a new HTTP API, wire protocol, SDK signature, process boundary, IPC, or transport. `readAndNormalize()` rejects an empty batch and batches over 500, validates required fields and directions, requires a stable non-empty `source_key`, normalizes offset-bearing timestamps to UTC, and preserves row order and duplicates. Duplicate handling remains with the existing attendance importer.

The connector retries `SocketException` and `TimeoutException` from `readRecords()` only. It defaults to three attempts with a 250 ms delay; configured `maxAttempts` is constrained to 1–5. Validation errors are not retried and no partial batch is returned. A future source adapter must translate transport disconnects and timeouts into `SocketException` or `TimeoutException` for this policy to apply. The protocol-specific reader/driver that obtains records from a ZKTeco device is not implemented. SDK ownership, device connection lifecycle, scheduling, and any 32-bit inter-process boundary remain pending an authorized implementation supported by licensed vendor material and a verified bridge contract.

## Implemented and pending

**Implemented in the existing attendance application:** device inventory and employee-code mappings; manual CSV/XLSX export import; event matching, encryption, duplicate/idempotency handling, audit logging, and unmapped-code review. Device export imports are file-based and do not establish that the device itself was contacted.

**Pending T033 / compatible licensed SDK and authorized validation:** protocol-specific reader/driver and ZKTeco device communication; model/firmware compatibility; SDK integration; automatic synchronization and scheduled polling; any 32-bit bridge; connection to a real unit; and proof of end-to-end operation. The connector's bounded retry logic and normalization are implemented, but no device source currently exercises them. No T033 branch, pull request, or issue is recorded as published in the task handoff context.

## Safety boundary

Do not access real attendance devices or their networks as part of this work. Do not delete or overwrite original attendance movements, and do not modify biometric fingerprints or templates. Attendance corrections must continue through the existing separate, audited correction workflow. Do not collect biometric templates; this integration concerns attendance movement records only.

Until the pending prerequisites and validation are complete, the application must not represent a ZKTeco device as connected, tested, or synchronized, must not claim automatic sync, and must not display a fabricated last-sync time. Use synthetic records for documentation and development examples.
