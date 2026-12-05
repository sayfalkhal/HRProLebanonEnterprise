# T07 host backup and restore source regression matrix

Baseline: W4 T07 installer branch `task/B010-W4-T07-installer` at `5a2d58652ecfdf25564ff837c01767402cecf34c`.
Coverage file: `host_backup_restore_source_test.dart`.
Execution status: **NOT RUN**. Owner authorization for tests remains required.

| Safety requirement | Source evidence asserted | Status |
| --- | --- | --- |
| Same-host administrator operation, local NTFS target, and restrictive ACL | Backup/restore check admin/local target/separation; helper resolves physical paths, rejects reparse points in target trees and applies inheritable SYSTEM/Administrators ACL | NOT RUN |
| Complete protected backup inputs | PostgreSQL custom database dump and globals export, host settings/version marker, TLS certificate/private key, API password, field key, owner password | NOT RUN |
| Versioned integrity manifest | Machine/mode/version/install/data roots, member lengths and SHA-256 hashes | NOT RUN |
| Encrypted and authenticated container | `HRPROB01` magic, `HRProHostBackup/1`, LocalMachine DPAPI key wrap with machine-derived entropy, AES-256-CBC, HMAC-SHA256 | NOT RUN |
| No overwrite and atomic finalization | Existing destination rejected, new container created exclusively, completed temp moved to final backup name | NOT RUN |
| Same-host/version/mode restore validation | Header/manifest identity checks, integrity authentication, required-member checks, traversal/reparse-point rejection, `pg_restore --list`, and globals comparison before mutation and again before checkpoint; only a validated matching random `\\restrict`/`\\unrestrict` pair is normalized, then all remaining dump text is hashed and compared | NOT RUN |
| Recoverable restore behavior | Encrypted current-state checkpoint and staging restore before swap, DB/file/ACL rollback on failure, cleanup limited to attempt-owned staging DB after confirmed rollback, candidate and previous DB names reported if rollback is incomplete | NOT RUN |

Cross-host disaster recovery and automatic backup retention/deletion are outside this slice.
