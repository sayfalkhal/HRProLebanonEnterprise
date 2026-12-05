# F48 report catalog source matrix

Scope: the company attendance and payroll report catalog in #242 / PR #416. The
catalog returns stable report IDs and `can_read` capability metadata only; it
does not read or return report rows, report values, filters, aggregates, or
exports. All cases below are source requirements only and remain **NOT RUN**.

| Actor / request | Expected response | Source assertion |
| --- | --- | --- |
| Active company actor with `employee.read_sensitive` and `employee.read` | Exact response has `attendance.can_read=true`, `payroll.can_read=true`. | Static gate assertion plus synthetic API request in `reports_catalog_api_source_test.dart`. |
| Active company actor with `employee.read_sensitive` and `employee.manage` | Both capabilities true. | Same row-visibility disjunction as the existing company attendance report; static and API cases. |
| Active company actor with `employee.read_sensitive` but neither `employee.read` nor `employee.manage` | Attendance false; payroll true. | Attendance combines sensitive and row visibility; payroll uses the existing sensitive-read gate; static and API cases. |
| Active company actor with employee read/manage but no `employee.read_sensitive` | Both capabilities false. | Sensitive read is required for both existing report surfaces; static and API cases. |
| User with no report capabilities or access to another company | Stable report IDs with both `can_read=false`; no report values or company identifiers. | Synthetic API cases assert exact response envelope and foreign-company behavior. |
| Branch-only actor with `employee.read_sensitive` and `employee.read` at one branch | Company attendance and payroll capabilities remain false. | The approved #242 contract keeps this catalog company-scoped; branch report discovery remains in the branch catalog. Synthetic API case in `reports_catalog_api_source_test.dart`. |
| Missing/invalid session token | HTTP 401; no catalog body. | API case covers missing token; request source resolves bearer token through `Store.sessionUser`; data capability query requires an active user. |
| Unsupported query parameter | HTTP 400 `invalid_report_catalog_request`. | API case plus request source assertion confirms all query parameters are rejected. |
| Non-GET method | HTTP 405 `method_not_allowed`. | API case; catalog has no writes or export actions. |
| No report values in any response | Only stable IDs and boolean capabilities appear. | API case checks exact response and asserts no employee/row/amount fields; static source asserts no report-table queries. |

`reports_catalog_source_test.dart` contains static source assertions for the
server-derived gates, active-user guard, stable IDs, lack of report-row queries,
authentication, method restriction, and query rejection. The synthetic HTTP/DB
cases are in `reports_catalog_api_source_test.dart`. Tests/build/analyze/format/
check/codegen/setup were **NOT RUN**.
