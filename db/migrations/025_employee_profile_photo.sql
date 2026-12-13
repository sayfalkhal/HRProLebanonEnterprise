CREATE TABLE hr.employee_profile_photo (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  version integer NOT NULL CHECK (version > 0),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 3000000),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,employee_id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
ALTER TABLE hr.employee_profile_photo ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_profile_photo_read ON hr.employee_profile_photo FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_profile_photo_create ON hr.employee_profile_photo FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
CREATE POLICY employee_profile_photo_update ON hr.employee_profile_photo FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'))
WITH CHECK (hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'));
