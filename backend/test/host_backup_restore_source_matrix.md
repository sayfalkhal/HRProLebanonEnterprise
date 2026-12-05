# T07 host backup and restore source regression matrix

Baseline: W4 T07 installer branch `task/B010-W4-T07-installer`, source contract supplied by W4 on 2026-12-05.
Coverage file: `host_backup_restore_source_test.dart`.
Execution status: **NOT RUN**. Owner authorization for tests remains required.

| Safety requirement | Source evidence asserted | Status |
| --- | --- | --- |
| Same-host administrator operation, local NTFS target, and restrictive ACL | Backup entrypoint checks admin/local target/separation; helper enforces NTFS and inheritable SYSTEM/Administrators ACL | NOT RUN |
| Complete protected backup inputs | PostgreSQL custom dump, host settings/version marker, TLS certificate/private key, API password, field key, owner password | NOT RUN |
| Versioned integrity manifest | Machine/mode/version/install/data roots, member lengths and SHA-256 hashes | NOT RUN |
| Encrypted and authenticated container | `HRPROB01` magic, `HRProHostBackup/1`, LocalMachine DPAPI key wrap with machine-derived entropy, AES-256-CBC, HMAC-SHA256 | NOT RUN |
| No overwrite and atomic finalization | Existing destination rejected, new container created exclusively, completed temp moved to final backup name | NOT RUN |
| Same-host/version/mode restore validation | Header/manifest identity checks, integrity authentication, required-member checks, traversal rejection, and `pg_restore` archive validation before mutation | NOT RUN |
| Recoverable restore behavior | Current-state encrypted checkpoint and staging restore before swap, rollback path on failure, no deletion of install/data roots | NOT RUN |

Cross-host disaster recovery and automatic backup retention/deletion are outside this slice.
