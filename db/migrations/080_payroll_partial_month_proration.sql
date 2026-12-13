ALTER TABLE hr.payroll_period
  ADD COLUMN salary_proration_basis text
  CHECK (salary_proration_basis IN ('calendar_day','scheduled_work_day'));
