ALTER TABLE hr.payroll_run_line
  DROP CONSTRAINT payroll_run_line_source_kind_check;
ALTER TABLE hr.payroll_run_line
  ADD CONSTRAINT payroll_run_line_source_kind_check
  CHECK (source_kind IN (
    'contract','leave','attendance','commission','compensation',
    'night_policy','bonus','incentive','custom_earning','advance','loan',
    'nssf_policy','income_tax_policy','approved_legal_deduction'
  ));
