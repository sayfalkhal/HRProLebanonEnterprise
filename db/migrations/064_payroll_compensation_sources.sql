ALTER TABLE hr.employee_compensation
  ADD COLUMN id uuid NOT NULL DEFAULT gen_random_uuid();

ALTER TABLE hr.employee_compensation
  ADD CONSTRAINT employee_compensation_company_id_id_key UNIQUE(company_id,id);

ALTER TABLE hr.payroll_run_line
  DROP CONSTRAINT payroll_run_line_source_kind_check;
ALTER TABLE hr.payroll_run_line
  ADD CONSTRAINT payroll_run_line_source_kind_check
  CHECK (source_kind IN ('contract','leave','attendance','commission','compensation'));
