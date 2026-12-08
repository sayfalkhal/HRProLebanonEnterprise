# T07 #290 fresh same-SID host reauthentication source matrix

Owner-approved scope: password-backed local/domain Windows Administrators,
fresh interactive reauthentication with exact current-user SID equality, and
fail-closed behavior for noninteractive/passwordless-only paths. No recovery
code or alternate account is accepted. Source assertions are **NOT RUN**;
Windows/runtime acceptance is **NOT RUN**.

| Invariant | Source coverage | Status |
|---|---|---|
| Current operator session | Existing Administrators membership is preserved and the current process token must be elevated. | NOT RUN |
| Fresh interactive login | Generic credential prompt without a save checkbox, rejects any reported save request, then `LogonUserW` interactive mode; no passwordless or recovery-code fallback. | NOT RUN |
| Localized prompt | Credential prompt caption and guidance follow the current UI culture in Arabic, English, or French. | NOT RUN |
| Same identity | Authenticated token SID must exactly match the elevated current user's SID and remain a member of built-in Administrators. | NOT RUN |
| Fail closed | Cancel, noninteractive session, prompt/unpack/logon failure, SID mismatch, or API failure returns denial before host operation. | NOT RUN |
| Secret handling | Native username/domain/password and packed credential buffers are securely zeroed and freed; no credential output/logging. | NOT RUN |
| Cleanup failure | Each buffer is independently zero-attempted and freed; a cleanup error is accumulated and rejects authorization after all buffers are attempted. | NOT RUN |
| Backup/restore gate | Each entry point calls the same-SID prompt after `ShouldProcess` and before writing backup data, decrypting a restore, or mutating host state. | NOT RUN |

The restore's internal pre-restore checkpoint invokes the backup entry point and
therefore requests its own fresh authentication. No reauthentication behavior
has been run on Windows; CredUI, token, and local/domain account behavior remain
unverified. No tests, checks, builds, analysis, formatting, setup, or key
operations were performed.
