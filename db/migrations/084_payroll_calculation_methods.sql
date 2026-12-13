ALTER TABLE hr.payroll_run_line
  ADD COLUMN calculation_method text NOT NULL
    DEFAULT 'legacy_method_not_recorded'
    CHECK (length(btrim(calculation_method)) BETWEEN 1 AND 80);

ALTER TABLE hr.payroll_run_line
  ALTER COLUMN calculation_method DROP DEFAULT;
