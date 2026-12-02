# Contract expiry alerts

The Employee Contracts screen shows signed fixed-term contracts whose end date falls from today through the company notice window. The date is evaluated in `Asia/Beirut`; ended contracts and unsigned drafts are excluded. Results are limited to 500 rows and contain the employee number, contract identifier, end date, and days remaining.

Each company defaults to a 30-day notice window. A manager with both `employee.manage` and `employee.read_sensitive` can set 1–365 days. Reads require `employee.read_sensitive`. Changes are idempotent and audited. A setting is saved per company.

The alert is informational and appears when the Employee Contracts screen loads or refreshes. It does not send email or device notifications, change contract status, renew contracts, or terminate employment. The window is a company preference, not a legal deadline. No Lebanese statutory period is assumed.

Deployment applies `db/migrations/033_contract_expiry_alerts.sql` and grants the API role access through `deploy/host/grant-runtime-role.sql`. The local development bootstrap also grants the least required table privileges to its isolated runtime role.
