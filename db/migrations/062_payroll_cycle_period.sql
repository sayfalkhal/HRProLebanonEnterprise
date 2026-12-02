ALTER TABLE hr.payroll_period
  DROP CONSTRAINT payroll_period_frequency_check;

ALTER TABLE hr.payroll_period
  ADD CONSTRAINT payroll_period_frequency_check
  CHECK (frequency IN (
    'weekly','biweekly','semimonthly','monthly','28_to_27','custom'));
