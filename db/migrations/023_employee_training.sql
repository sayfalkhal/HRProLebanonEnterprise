CREATE TABLE hr.employee_training_record (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  training_type text NOT NULL CHECK
    (training_type IN ('internal','external','other')),
  status text NOT NULL CHECK
    (status IN ('planned','in_progress','completed','cancelled')),
  starts_on date NOT NULL,
  ends_on date NOT NULL,
  duration_hours integer NOT NULL CHECK (duration_hours BETWEEN 0 AND 10000),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 32768),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_on >= starts_on),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_training_employee_idx
  ON hr.employee_training_record(company_id,employee_id,starts_on DESC,created_at DESC);
CREATE INDEX employee_training_status_idx
  ON hr.employee_training_record(company_id,status,ends_on);
ALTER TABLE hr.employee_training_record ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_training_read ON hr.employee_training_record FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_training_create ON hr.employee_training_record FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
CREATE POLICY employee_training_update ON hr.employee_training_record FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'))
WITH CHECK (hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.employee_training_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  training_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  action text NOT NULL CHECK (action IN ('recorded','status_changed')),
  version integer NOT NULL CHECK (version > 0),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 4096),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,training_id)
    REFERENCES hr.employee_training_record(company_id,employee_id,id)
);
CREATE INDEX employee_training_history_timeline_idx
  ON hr.employee_training_history(company_id,training_id,occurred_at DESC);
ALTER TABLE hr.employee_training_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_training_history_read ON hr.employee_training_history FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_training_history_append ON hr.employee_training_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());
