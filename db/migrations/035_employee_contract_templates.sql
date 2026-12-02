CREATE TABLE hr.employee_contract_template (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  payload_ciphertext bytea NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  archived_at timestamptz,
  PRIMARY KEY (company_id,id)
);

CREATE INDEX employee_contract_template_active_idx
  ON hr.employee_contract_template(company_id,updated_at DESC,id)
  WHERE archived_at IS NULL;

ALTER TABLE hr.employee_contract_template ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_contract_template_read
  ON hr.employee_contract_template FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_contract_template_insert
  ON hr.employee_contract_template FOR INSERT
  WITH CHECK (created_by=hr.actor_id() AND updated_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_contract_template_update
  ON hr.employee_contract_template FOR UPDATE
  USING (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'))
  WITH CHECK (updated_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
