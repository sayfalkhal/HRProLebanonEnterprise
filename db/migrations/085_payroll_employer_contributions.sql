ALTER TABLE hr.company_nssf_deduction_policy
  ADD COLUMN employer_rate_basis_points integer
    CHECK (employer_rate_basis_points BETWEEN 0 AND 10000);

ALTER TABLE hr.payroll_run_line
  DROP CONSTRAINT payroll_run_line_kind_check;
ALTER TABLE hr.payroll_run_line
  ADD CONSTRAINT payroll_run_line_kind_check
  CHECK (kind IN ('earning','deduction','employer_contribution'));
