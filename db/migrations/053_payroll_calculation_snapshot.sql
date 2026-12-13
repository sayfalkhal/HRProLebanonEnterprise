DO $$
DECLARE constraint_name name;
BEGIN
  FOR constraint_name IN
    SELECT conname FROM pg_constraint
    WHERE conrelid='hr.payroll_run'::regclass AND contype='c'
      AND pg_get_constraintdef(oid) LIKE '%status%'
  LOOP
    EXECUTE format('ALTER TABLE hr.payroll_run DROP CONSTRAINT %I',constraint_name);
  END LOOP;
END
$$;
ALTER TABLE hr.payroll_run ADD CONSTRAINT payroll_run_status_check
  CHECK (status IN ('draft','attendance_import','calculation','validation','review',
    'approval','locked','paid','accounting_exported'));

CREATE TABLE hr.payroll_run_line (
  company_id uuid NOT NULL,
  run_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  line_no integer NOT NULL CHECK (line_no > 0),
  code text NOT NULL CHECK (length(btrim(code)) BETWEEN 1 AND 80),
  kind text NOT NULL CHECK (kind IN ('earning','deduction')),
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  amount_minor bigint NOT NULL CHECK (amount_minor > 0),
  source_kind text NOT NULL CHECK (source_kind IN ('contract','leave','attendance')),
  source_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,run_id,employee_id,line_no),
  FOREIGN KEY(company_id,run_id) REFERENCES hr.payroll_run(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX payroll_run_line_employee_idx
  ON hr.payroll_run_line(company_id,run_id,employee_id,line_no);

CREATE TABLE hr.payroll_run_issue (
  company_id uuid NOT NULL,
  run_id uuid NOT NULL,
  issue_no integer NOT NULL CHECK (issue_no > 0),
  employee_id uuid,
  code text NOT NULL CHECK (length(btrim(code)) BETWEEN 1 AND 80),
  details jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(details)='object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,run_id,issue_no),
  FOREIGN KEY(company_id,run_id) REFERENCES hr.payroll_run(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX payroll_run_issue_employee_idx
  ON hr.payroll_run_issue(company_id,run_id,employee_id,issue_no);

ALTER TABLE hr.payroll_run_line ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.payroll_run_issue ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_run_line_read ON hr.payroll_run_line FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_line_insert ON hr.payroll_run_line FOR INSERT
  WITH CHECK (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_issue_read ON hr.payroll_run_issue FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_issue_insert ON hr.payroll_run_issue FOR INSERT
  WITH CHECK (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
