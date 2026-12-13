CREATE TABLE hr.company_leave_balance_policy (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL,
  leave_type text NOT NULL CHECK (leave_type IN
    ('annual','sick','unpaid','personal','other')),
  version integer NOT NULL CHECK (version > 0),
  effective_from date NOT NULL,
  configuration jsonb NOT NULL CHECK (
    jsonb_typeof(configuration) = 'object'
    AND pg_column_size(configuration) <= 16384
  ),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,leave_type,version),
  UNIQUE(company_id,leave_type,effective_from)
);

CREATE INDEX company_leave_balance_policy_effective_idx
  ON hr.company_leave_balance_policy(
    company_id,leave_type,effective_from DESC,version DESC);

ALTER TABLE hr.company_leave_balance_policy ENABLE ROW LEVEL SECURITY;
CREATE POLICY company_leave_balance_policy_read
  ON hr.company_leave_balance_policy FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY company_leave_balance_policy_insert
  ON hr.company_leave_balance_policy FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

REVOKE UPDATE,DELETE ON hr.company_leave_balance_policy FROM PUBLIC;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.company_leave_balance_policy TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.company_leave_balance_policy FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.company_leave_balance_policy TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.company_leave_balance_policy FROM hr_dev_api';
  END IF;
END
$$;
