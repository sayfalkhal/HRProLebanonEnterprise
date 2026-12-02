CREATE TABLE hr.company_night_shift_allowance_policy (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  effective_from date NOT NULL,
  lbp_minor_per_hour bigint NOT NULL CHECK (lbp_minor_per_hour >= 0),
  usd_minor_per_hour bigint NOT NULL CHECK (usd_minor_per_hour >= 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,effective_from),
  CHECK (lbp_minor_per_hour > 0 OR usd_minor_per_hour > 0)
);
CREATE INDEX company_night_shift_allowance_effective_idx
  ON hr.company_night_shift_allowance_policy(company_id,effective_from DESC);
ALTER TABLE hr.company_night_shift_allowance_policy ENABLE ROW LEVEL SECURITY;
CREATE POLICY company_night_shift_allowance_read
  ON hr.company_night_shift_allowance_policy FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY company_night_shift_allowance_insert
  ON hr.company_night_shift_allowance_policy FOR INSERT
  WITH CHECK (
    created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
  );

ALTER TABLE hr.payroll_run_line
  DROP CONSTRAINT payroll_run_line_source_kind_check;
ALTER TABLE hr.payroll_run_line
  ADD CONSTRAINT payroll_run_line_source_kind_check
  CHECK (source_kind IN (
    'contract','leave','attendance','commission','compensation','night_policy'
  ));
