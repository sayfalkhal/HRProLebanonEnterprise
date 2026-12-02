ALTER TABLE hr.company_payroll_income_tax_policy
  ADD COLUMN piecework_rate_basis_points integer
    CHECK (piecework_rate_basis_points BETWEEN 0 AND 10000);

COMMENT ON COLUMN hr.company_payroll_income_tax_policy.piecework_rate_basis_points IS
  'Effective-dated, source-reviewed piecework tax rate in basis points; NULL requires review and blocks piecework payroll tax.';

ALTER TABLE hr.payroll_run_income_tax_snapshot
  ADD COLUMN piecework_rate_basis_points integer
    CHECK (piecework_rate_basis_points BETWEEN 0 AND 10000);

COMMENT ON COLUMN hr.payroll_run_income_tax_snapshot.piecework_rate_basis_points IS
  'Immutable copy of the effective piecework tax rate used; NULL for methods where the rate does not apply or historical snapshots.';
