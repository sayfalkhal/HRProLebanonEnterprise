ALTER TABLE hr.company_payroll_income_tax_policy
  ADD COLUMN exempt_earning_codes text[] NOT NULL DEFAULT '{}';

ALTER TABLE hr.company_payroll_income_tax_policy
  ADD CONSTRAINT payroll_income_tax_earning_treatment_check
  CHECK (array_position(exempt_earning_codes,'') IS NULL
    AND NOT (eligible_earning_codes && exempt_earning_codes));
