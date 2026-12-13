# F41 EOS policy source registry source matrix

Source-only regression coverage for migration121 and the policy-source request
handler. All fixtures are synthetic. **NOT RUN**; this is not functional
acceptance. The suite covers the request handler directly and through the main
`Api` dispatcher at `/v1/companies/{company}/eos/policy-sources`. The feature
is `f400ea8` and entered batch/B010 via merge `4d145f5`.

| Contract area | Source assertion | Status/dependency |
|---|---|---|
| Exact company and permission scope | Company `employee.read_sensitive` can list; POST requires both company `employee.manage` and `employee.read_sensitive`. Sensitive-only cannot append. A branch-only actor with both permissions and an actor from another company are denied; foreign company POST also adds no row, receipt, or audit. | `api_integration_test.dart`; synthetic company actors; NOT RUN. |
| Metadata-only source record | POST accepts only the frozen source metadata fields (title, jurisdiction/reference, published/effective dates, optional SHA-256). GET returns those fields and no document/file contents. A caller-supplied `verification_status` is rejected. | The only accepted state is `unverified`; no verify, PATCH, or DELETE route exists. NOT RUN. |
| Version, replay, and provenance | Append returns only `{source:{id,source_version,verification_status,created_by,created_at}}`; versions advance within company scope. Exact operation replay returns the same minimal receipt; a changed canonical source under the same actor/op ID conflicts and preserves the original source row, audit, and receipt. | `operation_receipt` is keyed by synthetic actor/op ID; NOT RUN. |
| Audit privacy | One `employee.eos_policy_source_recorded` audit links the authenticated actor and source resource; details contain only source ID, version, and `unverified` state. Receipt/audit do not contain title, reference, or content hash. | Direct synthetic-row and audit assertions; NOT RUN. |
| Append-only enforcement | Runtime grants provide SELECT/INSERT only; API PATCH/DELETE and ID-targeted mutation paths are absent. Runtime UPDATE/DELETE fail, and source-table immutable trigger remains active even for the owner. Host `hrpro_api` and dev `hr_dev_api` grants are SELECT/INSERT with explicit UPDATE/DELETE revokes; no sequence or direct trigger-function EXECUTE grant is needed. | Grant setup is tracked with W4; no grant scripts are modified here. NOT RUN. |
| Invalid or denied writes | Invalid verification transition, reversed effective date window, changed-payload replay, and unauthorized POST do not add a source row, extra operation receipt, or audit event. | Counts/receipt are snapshotted before and after; NOT RUN. |
| Teardown | Test deletes only its synthetic receipt/audit/source rows inside an owner transaction savepoint with the immutable trigger disabled; rollback restores trigger state on cleanup failure. | No real policy documents or company data; NOT RUN. |
| Public dispatcher | Main `Api` dispatches the public company-scoped GET and POST routes to the same source request contract. | Feature `f400ea8`, integrated by batch merge `4d145f5`; direct-handler and dispatcher cases are source-only, NOT RUN. |

**Execution record:** tests/build/analyze/format/check/codegen/setup NOT RUN.
