# F48 report catalog source matrix

Scope: the company attendance and payroll report catalog in #242 / PR #416. The
catalog returns stable report IDs and `can_read` capability metadata only; it
does not read or return report rows, report values, filters, aggregates, or
exports. All cases below are source requirements only and remain **NOT RUN**.

| Actor / request | Expected response | Source assertion |
| --- | --- | --- |
| Active company actor with `employee.read_sensitive` and `employee.read` | `attendance.can_read=true`, `payroll.can_read=true` | `reports_catalog_source_test.dart` traces sensitive + employee row-read gate. |
| Active company actor with `employee.read_sensitive` and `employee.manage` | `attendance.can_read=true`, `payroll.can_read=true` | Same row-visibility disjunction as the existing company attendance report. |
| Active company actor with `employee.read_sensitive` but neither `employee.read` nor `employee.manage` | Attendance false; payroll true | Attendance combines sensitive and row visibility; payroll uses the existing sensitive-read gate. |
| Active company actor with employee read/manage but no `employee.read_sensitive` | Both capabilities false | Sensitive read is required for both existing report surfaces. |
| Disabled account or missing/invalid session token | HTTP 401; no catalog body | Request resolves the bearer token through `Store.sessionUser`; data capability query also requires an active user. |
| Unsupported query parameter | HTTP 400 `invalid_report_catalog_request` | Request rejects all query parameters. |
| Non-GET method | HTTP 405 `method_not_allowed` | Catalog has no writes or export actions. |
| User with no report capabilities | Both stable IDs with `can_read=false`; no report values | The response is static capability metadata, independent of report data. |

`reports_catalog_source_test.dart` contains source-only assertions for the
server-derived gates, active-user guard, stable IDs, lack of report-row queries,
authentication, method restriction, and query rejection. Tests/build/analyze/
format/check/codegen/setup were not run.
