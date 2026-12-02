# HR Pro Lebanon Enterprise

Native Windows desktop HR system for Lebanon.

## Developer reference
- [AGENTS.md — mandatory developer rules](AGENTS.md)
- [Development plan v1 — phases, roles, test policy and acceptance](docs/DEVELOPMENT_PLAN.md)
- [Project baseline — code inventory and evidence limits](docs/PROJECT_BASELINE.md)

The new reference supersedes the historical execution schedule **after owner approval**. Do not use historical percentages as release evidence. Existing source code and old documentation are preserved. Test execution is manual and manager-authorized only.

## Existing documentation and tools
- [Historical master execution order](docs/master-execution-order.txt), [original requirements](docs/requirements.md), [traceability matrix](docs/requirements_traceability.json) and [historical test plan](docs/test-plan.md)
- [Reference findings](docs/reference-and-environment.md) and [architecture decisions](docs/architecture.md)
- [Host deployment reference](docs/server200.md) and [portable Windows Host](docs/portable-host.md)
- [Existing project status](project_status.json) and [local progress dashboard](http://127.0.0.1:8787). Double-click `Open Development Dashboard.cmd` locally to open the existing dashboard. Its old progress model is not yet migrated to the new plan.

Use a separate development workspace. Load tool paths/cache locations with `. .\tools\development-environment.ps1` after reviewing the script. The development database must remain isolated from any installed or production PostgreSQL service. Use only synthetic data. Do not run tests or builds during coding; see AGENTS.md. Installer candidates in local artifacts are development builds.
