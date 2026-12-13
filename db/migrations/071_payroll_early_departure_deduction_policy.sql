CREATE TABLE hr.company_early_departure_deduction_policy (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  effective_from date NOT NULL,
  basis text NOT NULL DEFAULT 'scheduled_minute_proration'
    CHECK (basis='scheduled_minute_proration'),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,effective_from)
);
CREATE INDEX company_early_departure_deduction_effective_idx
  ON hr.company_early_departure_deduction_policy(company_id,effective_from DESC,id DESC);
ALTER TABLE hr.company_early_departure_deduction_policy ENABLE ROW LEVEL SECURITY;
CREATE POLICY company_early_departure_deduction_policy_read
  ON hr.company_early_departure_deduction_policy FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY company_early_departure_deduction_policy_insert
  ON hr.company_early_departure_deduction_policy FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
REVOKE UPDATE, DELETE ON hr.company_early_departure_deduction_policy FROM PUBLIC;
