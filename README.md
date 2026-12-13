# HR Pro Lebanon Enterprise

Native Windows desktop HR system for Lebanon.

## Project dashboard
- [لوحة المتابعة المباشرة — mobile dashboard](https://sayfalkhal.github.io/HRProLebanonEnterprise/) (requires one-time GitHub Pages activation)
- [Dashboard publication instructions](docs/PROJECT_DASHBOARD.md) · [Current published state](https://github.com/sayfalkhal/HRProLebanonEnterprise/blob/gh-pages/dashboard-status.json)

## Developer reference
- [AGENTS.md — mandatory developer rules](AGENTS.md)
- [Development plan v1.1 — phases, roles, test policy and acceptance](docs/DEVELOPMENT_PLAN.md)
- [Project baseline — code inventory and evidence limits](docs/PROJECT_BASELINE.md)
- [Manager protocol — continuous work, owner decision requests and instruction sync](docs/MANAGER_PROTOCOL.md)

The owner-approved reference supersedes the historical execution schedule. Do not use historical percentages as release evidence. Existing source code and old documentation are preserved. No tests may run until all six main development phases are completed and the project owner explicitly authorizes the final testing cycle. Prepare the testing environment only then, together with the owner. No automatic testing.

## Existing documentation and tools
- [Historical master execution order](docs/master-execution-order.txt), [original requirements](docs/requirements.md), [traceability matrix](docs/requirements_traceability.json) and [historical test plan](docs/test-plan.md)
- [Reference findings](docs/reference-and-environment.md) and [architecture decisions](docs/architecture.md)
- [Host deployment reference](docs/server200.md) and [portable Windows Host](docs/portable-host.md)
- [Existing project status](project_status.json) and [local progress dashboard](http://127.0.0.1:8787). Double-click `Open Development Dashboard.cmd` locally to open the existing dashboard. This is the historical local dashboard; the GitHub Pages dashboard above is the official manager-maintained view.

Use a separate development workspace. Load tool paths/cache locations with `. .\tools\development-environment.ps1` after reviewing the script. The development database must remain isolated from any installed or production PostgreSQL service. Use only synthetic data. Do not run tests, builds or analyze checks during the six development phases; see AGENTS.md. Installer candidates in local artifacts are development builds.
