# HR Pro Lebanon Enterprise

Windows desktop HR system for Lebanon. See the current development version in [project status](project_status.json).

- [Master execution order](docs/master-execution-order.txt), [tracked requirements](docs/requirements.md), [traceability matrix](docs/requirements_traceability.json) and [test plan](docs/test-plan.md)
- [Reference findings](docs/reference-and-environment.md) and [architecture decisions](docs/architecture.md)
- [Server200 target](docs/server200.md) and [portable Windows Host](docs/portable-host.md)
- [Live progress](http://127.0.0.1:8787). Double-click `Open Development Dashboard.cmd` to start the local page and open it in your browser.

Development is kept under `E:/HRProLebanonEnterprise`. Load tool paths and cache locations for the current session with `. .\tools\development-environment.ps1`. The PostgreSQL development cluster and database are isolated from the installed PostgreSQL Windows service. Use only synthetic data for tests. For Git on this exFAT drive, use the scoped option `git -c safe.directory=E:/HRProLebanonEnterprise`.

See [RESUME.md](RESUME.md) for the verified checkpoint and current work. Installer candidates in `artifacts/installers` are development builds.
