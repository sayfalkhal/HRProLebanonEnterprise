CREATE TABLE hr.company_nssf_deduction_policy (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  effective_from date NOT NULL,
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  employee_rate_basis_points integer NOT NULL
    CHECK (employee_rate_basis_points BETWEEN 0 AND 10000),
  wage_base_cap_minor bigint CHECK (wage_base_cap_minor > 0),
  eligible_earning_codes text[] NOT NULL
    CHECK (cardinality(eligible_earning_codes) > 0),
  legal_reference text NOT NULL CHECK (length(btrim(legal_reference)) BETWEEN 1 AND 240),
  legal_source_url text NOT NULL CHECK (legal_source_url ~ '^https://'),
  legal_reviewed_on date NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,effective_from,currency)
);
CREATE INDEX company_nssf_deduction_effective_idx
  ON hr.company_nssf_deduction_policy(company_id,currency,effective_from DESC,id DESC);
ALTER TABLE hr.company_nssf_deduction_policy ENABLE ROW LEVEL SECURITY;
CREATE POLICY company_nssf_deduction_policy_read
  ON hr.company_nssf_deduction_policy FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY company_nssf_deduction_policy_insert
  ON hr.company_nssf_deduction_policy FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
REVOKE UPDATE, DELETE ON hr.company_nssf_deduction_policy FROM PUBLIC;

ALTER TABLE hr.payroll_run_line DROP CONSTRAINT payroll_run_line_source_kind_check;
ALTER TABLE hr.payroll_run_line ADD CONSTRAINT payroll_run_line_source_kind_check
  CHECK (source_kind IN (
    'contract','leave','attendance','commission','compensation',
    'night_policy','bonus','incentive','custom_earning','advance','loan',
    'nssf_policy'
  ));
