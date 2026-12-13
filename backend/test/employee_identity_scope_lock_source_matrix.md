# Employee identity scope lock source matrix

**Migration:** `134_employee_identity_scope_lock.sql`, additive after B010's latest migration 133.
**Source coverage:** NOT RUN. No tests/checks/build/analyze/format/runtime were run.

| Requirement | Source evidence | Status |
|---|---|---|
| Subject is derived from the authenticated actor | Helper accepts only company and reads `hr.actor_id()`; there is no employee selector. | NOT RUN |
| Active identity and employee are serialized | Employee row is locked `FOR UPDATE`; active binding row is rechecked and locked `FOR SHARE` in the same transaction. | NOT RUN |
| Lifecycle transitions serialize | Lock order is employee, app_user, binding, matching termination and account-disable triggers before they revoke a binding. | NOT RUN |
| Current employee state is returned | Active, non-archived employee's current branch and version are returned; disabled users, revoked/missing bindings, and ended employees return no row. | NOT RUN |
| API privilege boundary | PUBLIC execution revoked; execution granted only to `hrpro_api` and `hr_dev_api`. Function uses a fixed safe search path. | NOT RUN |
| Direct binding row-lock privileges | Source coverage reads migration 126 and pins both API roles' SELECT/INSERT grants, UPDATE/DELETE revocations, and event mutation revocations, so binding locks stay inside the security-definer helper. | NOT RUN |

The existing `hr.lock_authorized_employee` locks only the employee and checks permissions; it does not lock or revalidate the identity-binding row. The stable `hr.employee_identity_subject` helper does not lock either row. This isolated helper closes both gaps without granting direct table mutation privileges.
