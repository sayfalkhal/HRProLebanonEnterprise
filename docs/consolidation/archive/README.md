# Consolidation archive — 2026-12-08

- The branch-tip inventory records all published heads at the snapshot, including the consolidation branch before this archive commit. Keep the verified full-history local bundle and original repository. This inventory alone is not a Git object backup.
- F13 referral client is a WIP source snapshot only, stored as `.dart.txt` outside the application. Do not import or enable it. Original commit: `23072273281ccc81e7d9d54fef7a1fe62c9c1043`.
- `gh-pages/` contains an exact copy of the published board files at `b2306bb2bf049de16d49099b8aeca945f5391ede`. It is an archive, not a new Pages deployment. The live board remains on gh-pages until its hosting configuration is migrated and verified.
- M2 confirmed stop and handoff on #695. M1's stop acknowledgement and unpublished work are unconfirmed (#348). Do not delete branches until backup and stop status have been verified.
- Tests/build/analyze/format/migrations NOT RUN. No functional acceptance is implied.
