ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;
ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check
  CHECK (action IN ('created','updated','transferred','suspended','reactivated',
    'rehired','terminated','archived','compensation_changed','contract_added'));

CREATE TABLE hr.employee_contract (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  contract_type text NOT NULL CHECK (contract_type IN
    ('open_ended','fixed_term','part_time','temporary','consultancy','internship')),
  starts_on date NOT NULL,
  ends_on date,
  probation_ends_on date,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','signed','terminated')),
  payload_ciphertext bytea NOT NULL CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 16384),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_on IS NULL OR ends_on >= starts_on),
  CHECK (probation_ends_on IS NULL OR probation_ends_on >= starts_on),
  CHECK (contract_type = 'fixed_term' OR ends_on IS NULL),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_contract_timeline_idx
  ON hr.employee_contract(company_id,employee_id,starts_on DESC,created_at DESC);
ALTER TABLE hr.employee_contract ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_contract_read ON hr.employee_contract FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_contract_append ON hr.employee_contract FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());

