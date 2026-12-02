CREATE POLICY employee_contract_status_edit ON hr.employee_contract FOR UPDATE
USING (hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'))
WITH CHECK (hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'));

