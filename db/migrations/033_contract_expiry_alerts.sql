CREATE TABLE hr.contract_expiry_settings (
  company_id uuid PRIMARY KEY REFERENCES hr.company(id),
  notice_days integer NOT NULL DEFAULT 30 CHECK (notice_days BETWEEN 1 AND 365),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE hr.contract_expiry_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY contract_expiry_settings_read ON hr.contract_expiry_settings
  FOR SELECT USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY contract_expiry_settings_insert ON hr.contract_expiry_settings
  FOR INSERT WITH CHECK (updated_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY contract_expiry_settings_update ON hr.contract_expiry_settings
  FOR UPDATE USING (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'))
  WITH CHECK (updated_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
