# F41 EOS policy-source text constraint source matrix

Base pin: `batch/B010@038785f5f4f0ec79fdc6c4691777e67a9c882bb0`.

| Boundary | Evidence | State |
|---|---|---|
| API text validation | `_text` rejects ASCII control characters in source title, jurisdiction reference, and source reference. | Source-pinned; NOT RUN |
| Database direct-write parity | Migration121 already rejects control characters in source reference but did not apply the same constraint to title or jurisdiction reference; migration147 adds both. | Source-pinned; NOT RUN |
| Historical rows | New checks are `NOT VALID`: existing immutable metadata is not scanned or rewritten; new and changed rows are checked. | Source-pinned; NOT RUN |
| Permissions/versioning | Migration147 changes no RLS, grant, event, or version behavior. | NOT RUN |
| Execution | Tests/checks/build/analyze/format/setup were not run. | NOT RUN |

The gap is specifically the direct DML contract: the source API rejects ASCII controls, while the database table constraints only enforced this for `source_reference`. The additive migration aligns `source_title` and `jurisdiction_reference` with the API without rejecting historical rows during migration.
