# ZKTeco integration boundary

## Status and evidence

- Model configuration: `OWNER-CONFIRMED / RUNTIME UNVERIFIED` (Luna 6 High). Runtime metadata is unavailable in this session; this records the owner's confirmation without claiming technical verification.
- The existing inventory and import behavior described below is present in main. T033's generic device-adapter contract is published on branch `task/T033-attendance-device-contract` at `292682eb`, but is not merged into main. Do not treat that branch contract or T034 integration as part of main until merged.
- T034 depends on T033. Merge T033 before merging T034 so the integration can target the shared contract and registry. This dependency does not imply that a ZKTeco protocol driver, live device communication, vendor SDK, or bridge is implemented.
- The available repository requirements identify ZKTeco as a device family and say that a separate 32-bit bridge may be needed for SDKs that require it. The repository does not establish an SDK license, supported device model/firmware, authorized physical test unit, vendor protocol, or bridge contract.
- Existing behavior is described in [attendance device inventory](attendance-device-inventory.md), [attendance core](attendance-core.md), and the F22 section of [requirements](requirements.md).

## Existing application contract

The existing company-scoped device import endpoint is:

```http
POST /v1/companies/{company}/attendance/devices/{device}/import
```

It accepts `format` as `csv` or `excel` and a non-empty `records` array of at most 500 entries. Each entry contains `external_user_code`, `occurred_at`, `direction`, and optional `source_key`. The desktop import client sends this shape to the backend. This contract imports already-exported attendance data; it is not a device communication protocol and does not define a ZKTeco wire format or SDK call.

The existing import path resolves the selected device and the latest employee mapping for an external user code, retains unmatched codes for later review, associates movements with the selected device, handles source-key idempotency and duplicate movements, encrypts sensitive code values, and audits import results. Preserve these existing company and permission boundaries and append-only event semantics. Do not add a parallel ZKTeco-specific attendance route or bypass the current import path.

## T033 adapter contract and T034 dependency

T033 defines the shared `AttendanceDeviceAdapter` contract, the `AttendanceMovement.normalize()` / `toImportRecord()` conversion path, and a general adapter registry. `AttendanceMovement.normalize()` generates stable `sourceKey` and `idempotencyKey` values; `sourceEventId` is optional. These symbols and registry support are on T033's published branch, not in main.

The T033 `AttendanceMovementDirection` contract accepts `inbound` / `outbound` aliases and normalizes them to `in` / `out`. The existing Attendance API also supports `break_start`, `break_end`, and `unknown`, but those directions are not covered by the described T033 aliases. No mapping from ZKTeco codes to any direction is assumed. Supporting device events beyond inbound/outbound requires an explicit contract decision or extension before implementing such a mapping.

The T034 branch implementation conforms to that contract: `ZktecoConnector implements AttendanceDeviceAdapter`, exposes `manufacturer` and `adapterVersion`, delegates `normalize()` to `AttendanceMovement.normalize()`, and provides `readAndNormalize({required deviceId})` returning `AttendanceMovement` records from `ZktecoAttendanceReader.readRecords()`. Input rows may supply `occurred_at` as a `DateTime` or offset-bearing timestamp string; `source_event_id` is optional. Stable `sourceKey` / `idempotencyKey` generation comes from T033's shared normalizer. The connector preserves batch order and duplicate rows; the existing attendance importer applies duplicate and idempotency handling.

The `ZktecoAttendanceReader` boundary accepts already-decoded records. It is a seam for a future source implementation, not a vendor protocol reader or SDK implementation. T034 depends on T033 and its branch imports the T033 contract. T033 must be merged before T034 is built or integrated. Until then, neither the T033 contract nor the T034 adapter is part of main. Do not alter the general registry or the existing import API for this documentation or integration.


## Implemented and pending

**Implemented in the existing attendance application:** device inventory and employee-code mappings; manual CSV/XLSX export import; event matching, encryption, duplicate/idempotency handling, audit logging, and unmapped-code review. Device export imports are file-based and do not establish that the device itself was contacted.

**Pending T033 merge / compatible licensed SDK and authorized validation:** merging T033 into main before building or integrating T034; a protocol-specific vendor reader/driver and ZKTeco device communication; model/firmware compatibility; licensed SDK integration; automatic synchronization and scheduled polling; any 32-bit bridge; connection to a real unit; and proof of end-to-end operation. The T034 connector's normalization and bounded retry logic are implemented against the shared contract, but no vendor reader currently exercises them. T033 is published at `task/T033-attendance-device-contract` (`292682eb`) and is not yet merged.

## Safety boundary

Do not access real attendance devices or their networks as part of this work. Do not delete or overwrite original attendance movements, and do not modify biometric fingerprints or templates. Attendance corrections must continue through the existing separate, audited correction workflow. Do not collect biometric templates; this integration concerns attendance movement records only.

Until the pending prerequisites and validation are complete, the application must not represent a ZKTeco device as connected, tested, or synchronized, must not claim automatic sync, and must not display a fabricated last-sync time. Use synthetic records for documentation and development examples.
