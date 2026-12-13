CREATE POLICY payroll_run_transition ON hr.payroll_run FOR UPDATE
  USING (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'))
  WITH CHECK (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
