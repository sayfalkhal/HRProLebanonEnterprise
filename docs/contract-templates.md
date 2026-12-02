# Company contract templates

Contract templates are scoped to one company and require both `employee.manage` and `employee.read_sensitive` to create, edit, or archive. Template content is encrypted at rest with a company-specific encryption context. Audit events identify the template and version without copying its title or terms into the audit record.

An authorized user can create and edit a template with a contract type, title, work location, salary and currency, pay frequency, allowances, hours, annual leave days, schedule, terms, and clauses. Edits use optimistic version checks. Archiving is reversible in the database only through an authorized administrative recovery process; archived entries no longer appear in the regular template picker.

When a user selects a company template while drafting an employee contract, the saved contract fields are prefilled. Employee-specific start, end, and probation dates remain to be entered for that employee. Applying a template copies the current values into a new draft; later edits to the template do not rewrite existing contracts. The feature does not author or certify legal language. Lebanese legal terms require independent review before production use.

The development and acceptance tests use synthetic data. No production Host or Server200 deployment is implied by this feature.
