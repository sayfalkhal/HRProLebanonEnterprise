CREATE TABLE hr.payroll_period (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 100),
  frequency text NOT NULL CHECK (frequency IN (
    'weekly','biweekly','semimonthly','monthly','custom')),
  starts_on date NOT NULL,
  ends_on date NOT NULL,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,name,starts_on,ends_on),
  CHECK (ends_on >= starts_on)
);

CREATE INDEX payroll_period_company_dates_idx
  ON hr.payroll_period(company_id,starts_on DESC,ends_on DESC);

CREATE TABLE hr.payroll_run (
  company_id uuid NOT NULL,
  id uuid NOT NULL,
  period_id uuid NOT NULL,
  run_number integer NOT NULL CHECK (run_number > 0),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN (
    'draft','attendance_import','calculation','validation','review',
    'approval','locked','paid','accounting_exported')),
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,period_id,run_number),
  FOREIGN KEY(company_id,period_id)
    REFERENCES hr.payroll_period(company_id,id),
  CHECK (status='draft')
);

CREATE INDEX payroll_run_period_idx
  ON hr.payroll_run(company_id,period_id,run_number DESC);

ALTER TABLE hr.payroll_period ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.payroll_run ENABLE ROW LEVEL SECURITY;

CREATE POLICY payroll_period_read ON hr.payroll_period FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_period_insert ON hr.payroll_period FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_read ON hr.payroll_run FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_insert ON hr.payroll_run FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
