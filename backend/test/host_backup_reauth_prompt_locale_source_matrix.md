# T07 #290 credential prompt locale and local-domain source matrix

**Source dependency:** PR #547 at `9a6f1d777669937c0a0ad9cfcba1d2bac79f5e78`.
Base: `batch/B010@11d9ce462073f95e0e862189ab2e27c7406da5e5`.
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
