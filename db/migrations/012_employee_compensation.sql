ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;
ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check
  CHECK (action IN ('created','updated','suspended','reactivated','rehired',
    'terminated','archived','compensation_changed'));

CREATE TABLE hr.employee_compensation (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  effective_from date NOT NULL,
  revision integer NOT NULL CHECK (revision > 0),
  payload_ciphertext bytea NOT NULL
    CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 8192),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,employee_id,effective_from,revision),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_compensation_timeline_idx
  ON hr.employee_compensation(company_id,employee_id,effective_from DESC,revision DESC);
ALTER TABLE hr.employee_compensation ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_compensation_read ON hr.employee_compensation FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_compensation_append ON hr.employee_compensation FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
    AND created_by=hr.actor_id());
