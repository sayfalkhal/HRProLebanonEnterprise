# F41 EOS policy source registry source matrix

Source-only regression coverage for migration121 and the policy-source request
handler. All fixtures are synthetic. **NOT RUN**; this is not functional
acceptance. The current #401 stack adds the request class but does not register
it in the main `Api` dispatcher, so the integration test mounts that handler on
an isolated HTTP listener; full-dispatch coverage depends on the dispatcher
integration.

| Contract area | Source assertion | Status/dependency |
|---|---|---|
| Exact company and permission scope | Company `employee.read_sensitive` can list; POST requires both company `employee.manage` and `employee.read_sensitive`. Sensitive-only cannot append. A branch-only actor with both permissions and an actor from another company are denied; foreign company POST also adds no row, receipt, or audit. | `api_integration_test.dart`; synthetic company actors; NOT RUN. |
| Metadata-only source record | POST accepts only the frozen source metadata fields (title, jurisdiction/reference, published/effective dates, optional SHA-256). GET returns those fields and no document/file contents. A caller-supplied `verification_status` is rejected. | The only accepted state is `unverified`; no verify, PATCH, or DELETE route exists. NOT RUN. |
| Version, replay, and provenance | Append returns only `{source:{id,source_version,verification_status,created_by,created_at}}`; versions advance within company scope. Exact operation replay returns the same minimal receipt and leaves one source row/audit. | `operation_receipt` is keyed by synthetic actor/op ID; NOT RUN. |
| Audit privacy | One `employee.eos_policy_source_recorded` audit links the authenticated actor and source resource; details contain only source ID, version, and `unverified` state. Receipt/audit do not contain title, reference, or content hash. | Direct synthetic-row and audit assertions; NOT RUN. |
| Append-only enforcement | Runtime grants provide SELECT/INSERT only; API PATCH/DELETE and ID-targeted mutation paths are absent. Runtime UPDATE/DELETE fail, and source-table immutable trigger remains active even for the owner. Host `hrpro_api` and dev `hr_dev_api` grants are SELECT/INSERT with explicit UPDATE/DELETE revokes; no sequence or direct trigger-function EXECUTE grant is needed. | Grant setup is tracked with W4; no grant scripts are modified here. NOT RUN. |
| Invalid or denied writes | Invalid verification transition and unauthorized POST do not add a source row, operation receipt, or audit event. | Counts are snapshotted before/after; NOT RUN. |
| Teardown | Test deletes its own receipt/audit/source row only inside an owner transaction savepoint with the immutable trigger disabled; rollback restores trigger state on cleanup failure. | No real policy documents or company data; NOT RUN. |

**Execution record:** tests/build/analyze/format/check/codegen/setup NOT RUN.
