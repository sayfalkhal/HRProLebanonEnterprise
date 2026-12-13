# T07 #290 credential prompt locale and local-domain source matrix

**Source dependency:** PR #547 merged as `686cc2a76d43dcc360f1e9eafdff6c932fe0c39e`.
Base: `batch/B010@77f690399cbdacdd1d7e6f068ce60c079a7fd89f`.
All assertions are source-only and **NOT RUN**. Windows/CredUI behavior and
local/domain authentication remain unverified.

| Invariant | Source assertion | Status |
|---|---|---|
| Current interface locale | Select Arabic, French, or English prompt branch from `CurrentUICulture`; English is the fallback. | NOT RUN |
| Localized operation prompt | Source assertions pin each Arabic, French, and English `isBackup ? backup label : restore label` pair in its locale branch. | NOT RUN |
| Local account input | An empty unpacked domain becomes a null domain pointer for `LogonUserW`, selecting the local account database. | NOT RUN |
| Domain account input | A nonempty unpacked domain is passed through unchanged to `LogonUserW`. | NOT RUN |
| Operation allowlist | Only `backup` and `restore` are accepted by the reauthentication helper. | NOT RUN |

No PowerShell/C# compilation, Windows execution, tests, checks, builds, analysis,
formatting, setup, or key operations were run. This matrix does not establish
functional or security acceptance.
