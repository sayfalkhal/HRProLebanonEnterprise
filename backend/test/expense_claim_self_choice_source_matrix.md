# F42 identity-bound expense choice source matrix

**Source dependency:** PR #574 head `a41b9ac4a6ba06a5f4cf869d4fdc2f1ac18ed778`.
Coverage is source-only and **NOT RUN**.

| Invariant | Source assertion | Status |
|---|---|---|
| Exact self route | `GET /v1/companies/{company}/my-expense-claim-choices` has no branch or employee selector. | NOT RUN |
| Bound identity | The read derives employee identity with `hr.employee_identity_subject(company)`. | NOT RUN |
| Derived branch | The employee's branch is read from `hr.employee` in the same transaction; no client branch is accepted. | NOT RUN |
| Permission | Choice access requires existing `expense.claim.submit` and `employee.read_sensitive` at the derived exact scope. | NOT RUN |
| Exact active choices | Category and currency lookups filter by derived branch/company scope and `active`. | NOT RUN |
| Response minimization | Response contains categories, currencies, and capability only; no employee/branch ID. | NOT RUN |
| Manager configuration preserved | Existing category/currency configuration routes remain available and unchanged. | NOT RUN |

No tests, checks, builds, analysis, formatting, setup, or runtime execution were performed.
