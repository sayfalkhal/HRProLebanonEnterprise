# F46 employee training result link source matrix

Baseline: W4 source commit `a37ec88c3c97b26fdf0408b3067b8a213d36f75a`.
Coverage file: `employee_training_session_result_source_test.dart`.
Execution status: **NOT RUN**. Owner authorization for tests remains required.

| Requirement | Source assertion | Status |
| --- | --- | --- |
| Existing training list returns linked result ID | List query selects `session_result_id::text`; response map returns the nullable row value | NOT RUN |
| No broader read scope | Existing employee-specific `employee.read_sensitive` check occurs before the query; SQL remains filtered by both company and employee | NOT RUN |
| Existing GET route is preserved | Route passes its path company and employee into the existing list method and keeps the same response envelope | NOT RUN |
| Link is nullable and constrained | Migration adds a nullable column with company/employee/result foreign key; trigger permits only explicitly approved result rows | NOT RUN |
