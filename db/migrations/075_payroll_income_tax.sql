CREATE TABLE hr.company_payroll_income_tax_policy (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  effective_from date NOT NULL,
  eligible_earning_codes text[] NOT NULL
    CHECK (cardinality(eligible_earning_codes) > 0
      AND array_position(eligible_earning_codes,'') IS NULL),
  annual_brackets jsonb NOT NULL
    CHECK (jsonb_typeof(annual_brackets)='array'
      AND jsonb_array_length(annual_brackets) BETWEEN 1 AND 20),
  annual_personal_deduction_lbp_minor bigint NOT NULL
    CHECK (annual_personal_deduction_lbp_minor >= 0),
  annual_spouse_deduction_lbp_minor bigint NOT NULL
    CHECK (annual_spouse_deduction_lbp_minor >= 0),
  annual_child_deduction_lbp_minor bigint NOT NULL
    CHECK (annual_child_deduction_lbp_minor >= 0),
  daily_deduction_per_worked_day_lbp_minor bigint NOT NULL
    CHECK (daily_deduction_per_worked_day_lbp_minor >= 0),
  legal_reference text NOT NULL
    CHECK (length(btrim(legal_reference)) BETWEEN 1 AND 240),
  legal_source_url text NOT NULL CHECK (legal_source_url ~ '^https://'),
  legal_reviewed_on date NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,effective_from)
);
CREATE INDEX company_payroll_income_tax_effective_idx
  ON hr.company_payroll_income_tax_policy(company_id,effective_from DESC,id DESC);

CREATE TABLE hr.company_payroll_tax_fx_rate (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  tax_month date NOT NULL CHECK (extract(day FROM tax_month)=1),
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$' AND currency<>'LBP'),
  lbp_per_currency_unit_numerator bigint NOT NULL
    CHECK (lbp_per_currency_unit_numerator > 0),
  lbp_per_currency_unit_denominator bigint NOT NULL
    CHECK (lbp_per_currency_unit_denominator > 0),
  rate_source_reference text NOT NULL
    CHECK (length(btrim(rate_source_reference)) BETWEEN 1 AND 240),
  rate_source_url text NOT NULL CHECK (rate_source_url ~ '^https://'),
  reviewed_on date NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,tax_month,currency)
);
CREATE INDEX company_payroll_tax_fx_lookup_idx
  ON hr.company_payroll_tax_fx_rate(company_id,currency,tax_month DESC,id DESC);

CREATE TABLE hr.payroll_run_income_tax_snapshot (
  company_id uuid NOT NULL,
  run_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  policy_id uuid NOT NULL,
  tax_year integer NOT NULL CHECK (tax_year BETWEEN 2000 AND 2200),
  tax_month date NOT NULL CHECK (extract(day FROM tax_month)=1),
  method text NOT NULL CHECK (method IN (
    'progressive','daily_paid_hourly','piecework')),
  taxable_income_period_lbp_minor bigint NOT NULL
    CHECK (taxable_income_period_lbp_minor >= 0),
  taxable_income_to_date_lbp_minor bigint NOT NULL
    CHECK (taxable_income_to_date_lbp_minor >= taxable_income_period_lbp_minor),
  taxable_base_to_date_lbp_minor bigint NOT NULL
    CHECK (taxable_base_to_date_lbp_minor >= 0),
  prior_withheld_tax_lbp_minor bigint NOT NULL
    CHECK (prior_withheld_tax_lbp_minor >= 0),
  tax_due_to_date_lbp_minor bigint NOT NULL
    CHECK (tax_due_to_date_lbp_minor >= 0),
  withholding_lbp_minor bigint NOT NULL CHECK (withholding_lbp_minor >= 0),
  credit_to_date_lbp_minor bigint NOT NULL CHECK (credit_to_date_lbp_minor >= 0),
  tax_days_to_date integer NOT NULL CHECK (tax_days_to_date BETWEEN 1 AND 360),
  fx_rate_snapshot jsonb NOT NULL
    CHECK (jsonb_typeof(fx_rate_snapshot)='object'),
  employee_declaration_snapshot jsonb NOT NULL
    CHECK (jsonb_typeof(employee_declaration_snapshot)='object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,run_id,employee_id),
  FOREIGN KEY(company_id,run_id)
    REFERENCES hr.payroll_run(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,policy_id)
    REFERENCES hr.company_payroll_income_tax_policy(company_id,id)
);
CREATE INDEX payroll_run_income_tax_year_idx
  ON hr.payroll_run_income_tax_snapshot(company_id,employee_id,tax_year,tax_month);

ALTER TABLE hr.company_payroll_income_tax_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.company_payroll_tax_fx_rate ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.payroll_run_income_tax_snapshot ENABLE ROW LEVEL SECURITY;

CREATE POLICY company_payroll_income_tax_policy_read
  ON hr.company_payroll_income_tax_policy FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY company_payroll_income_tax_policy_insert
  ON hr.company_payroll_income_tax_policy FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY company_payroll_tax_fx_rate_read
  ON hr.company_payroll_tax_fx_rate FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY company_payroll_tax_fx_rate_insert
  ON hr.company_payroll_tax_fx_rate FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_income_tax_snapshot_read
  ON hr.payroll_run_income_tax_snapshot FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_income_tax_snapshot_insert
  ON hr.payroll_run_income_tax_snapshot FOR INSERT
  WITH CHECK (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

REVOKE UPDATE, DELETE ON hr.company_payroll_income_tax_policy FROM PUBLIC;
REVOKE UPDATE, DELETE ON hr.company_payroll_tax_fx_rate FROM PUBLIC;
REVOKE UPDATE, DELETE ON hr.payroll_run_income_tax_snapshot FROM PUBLIC;

ALTER TABLE hr.payroll_run_line DROP CONSTRAINT payroll_run_line_source_kind_check;
ALTER TABLE hr.payroll_run_line ADD CONSTRAINT payroll_run_line_source_kind_check
  CHECK (source_kind IN (
    'contract','leave','attendance','commission','compensation',
    'night_policy','bonus','incentive','custom_earning','advance','loan',
    'nssf_policy','income_tax_policy'
  ));
