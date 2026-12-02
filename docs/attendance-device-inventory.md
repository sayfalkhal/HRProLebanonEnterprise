# Attendance device inventory

The device screen supports local inventory entries and employee-code mappings. A manager with employee-management and sensitive-read permissions can register multiple devices with a name, manufacturer, model, optional serial number, optional IP address and port, and optional branch. IP addresses are validated as literal addresses and must be supplied together with a valid port.

Registration is configuration only. It does not open a socket, test a connection, configure communication credentials, import records, synchronize, or contact a physical device. Every row is displayed as “not connected · not tested”; automatic synchronization is disabled and no last-sync timestamp is claimed. Vendor integration remains pending until compatible, licensed SDK/API support and an authorized test device are available.

An authorized manager can link a device's external user code to an active employee. The external code is encrypted with the Host field-encryption key. A keyed HMAC fingerprint is stored separately for matching latest mappings without retaining a plaintext lookup key. Remapping adds a new record and leaves prior mappings intact. Audit events exclude serial numbers, IP addresses, and external user codes. These fields and mappings are protected by the sensitive employee-read permission.

Migration 040 adds the append-only mapping table. The API runtime role can select and insert mappings but cannot update or delete them. Device inventory rows can be listed and created; configuration editing, archival controls, communication settings, connection tests, device logs, manual or automatic sync, retries, manufacturer adapters, and 32-bit vendor bridges remain unimplemented. No biometric templates are collected.

Verification uses synthetic database and UI fixtures only. No physical device or Server200 was contacted.
