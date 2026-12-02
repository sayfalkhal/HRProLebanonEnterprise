# Development progress calculation

The dashboard stores a fixed weight for each phase task and each of the 30 modules in `project_status.json`. Completed phase tasks earn their full weight. Each module's weight is shared across its traceable requirements: the completed requirement count earns 90% of that module's weight in equal parts. The remaining 10% is earned only after all module requirements are complete and the module's acceptance evidence is recorded.

In-progress, testing, failed, blocked, and pending requirements do not count as completed. They appear in the module detail list and the current-task/status log, but do not increase the percentage. The overall result is rounded down to a whole percent. A result of 100% is held at 99% until every required dashboard check is marked Completed.

This keeps the total responsive to completed work inside a large module while reserving explicit weight for its final acceptance.
