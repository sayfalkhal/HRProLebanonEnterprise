# Host installer safety source matrix

Source review only at B010@8fa11ea. No Windows installer, PowerShell provisioning,
database setup, build, test, or check was executed. All runtime acceptance remains
**NOT RUN**. See [host backup and restore matrix](host-backup-restore-source-matrix.md)
for the new source-only same-host backup/restore coverage.

| Acceptance item | Source behavior | Runtime acceptance |
| --- | --- | --- |
| Recognize an existing supported release | The installer reads the version marker or Inno uninstall version. Version `0.1.0` is recognized; an in-place migration workflow is not included in this package, so it refuses the upgrade before file/service/data mutation. Same-host backup and restore utilities are available separately, but do not enable installer upgrades. | NOT RUN |
| Reject an unsupported or unversioned existing release before mutation | The installer checks the version marker, uninstall registration, existing data folder, nonempty install folder, and Host services in `PrepareToInstall`. The provisioner repeats marker/data/service preflight before creating the data folder. | NOT RUN |
| Preserve data, configuration, and secrets on failure | Failure handling stops and removes only services registered by this attempt and removes the Event Log source only if this attempt created it. It does not delete the database, TLS, generated credentials, encryption key, API settings, or data directory. | NOT RUN |
| Recoverable failure instructions | The provisioner writes `HRProLebanon-install-recovery.txt` into a data directory created by this attempt and reports the preserved paths, cleanup status, backup requirement, and recovery caution. Setup failure points to the note and log. | NOT RUN |
| Marker records a completed setup | The version marker is written only after migrations, first administrator enrollment, API service startup, and startup policy succeed. | NOT RUN |
| First administrator input validation feedback | Username, minimum password length, and required/maximum company-name validation errors are field-specific. Prompts and failures use Arabic, English, or French based on the Windows UI culture, with English fallback; the password remains a `SecureString` and input values are not echoed in errors. | NOT RUN |
| Same-host encrypted backup and restore | New `Backup-Host.ps1` and `Restore-Host.ps1` utilities create authenticated, DPAPI-wrapped backups and use a current-state checkpoint plus staged database/file rollback. They do not enable automatic or in-place installer upgrades. | NOT RUN |
| Host/Standalone Windows install, interruption, and recovery | No Windows runtime evidence was collected. | NOT RUN |
