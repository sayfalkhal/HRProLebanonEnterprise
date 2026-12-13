CREATE TABLE hr.company_leave_pay_policy (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL,
  leave_type text NOT NULL CHECK (leave_type IN ('annual','sick','unpaid','personal','other')),
  paid_basis_points integer NOT NULL CHECK (paid_basis_points BETWEEN 0 AND 10000),
  unit_basis text NOT NULL CHECK (unit_basis IN ('calendar_day','scheduled_work_day')),
  units_per_payroll_period integer NOT NULL CHECK (units_per_payroll_period BETWEEN 1 AND 1000),
  effective_from date NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,leave_type,effective_from)
);

CREATE INDEX company_leave_pay_policy_effective_idx
  ON hr.company_leave_pay_policy(company_id,leave_type,effective_from DESC);

ALTER TABLE hr.company_leave_pay_policy ENABLE ROW LEVEL SECURITY;
CREATE POLICY company_leave_pay_policy_read
  ON hr.company_leave_pay_policy FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY company_leave_pay_policy_insert
  ON hr.company_leave_pay_policy FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
