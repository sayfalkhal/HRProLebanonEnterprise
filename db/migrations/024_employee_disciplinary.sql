CREATE TABLE hr.employee_disciplinary_record (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  record_type text NOT NULL CHECK
    (record_type IN ('conduct','attendance','safety','policy','other')),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','closed')),
  recorded_on date NOT NULL,
  follow_up_on date,
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 32768),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (follow_up_on IS NULL OR follow_up_on >= recorded_on),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_disciplinary_employee_idx
  ON hr.employee_disciplinary_record(company_id,employee_id,recorded_on DESC,created_at DESC);
CREATE INDEX employee_disciplinary_open_idx
  ON hr.employee_disciplinary_record(company_id,status,follow_up_on)
  WHERE status='open';
ALTER TABLE hr.employee_disciplinary_record ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_disciplinary_read ON hr.employee_disciplinary_record FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_disciplinary_create ON hr.employee_disciplinary_record FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
CREATE POLICY employee_disciplinary_update ON hr.employee_disciplinary_record FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'))
WITH CHECK (hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.employee_disciplinary_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  record_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  action text NOT NULL CHECK (action IN ('recorded','closed')),
  version integer NOT NULL CHECK (version > 0),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 4096),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,record_id)
    REFERENCES hr.employee_disciplinary_record(company_id,employee_id,id)
);
CREATE INDEX employee_disciplinary_history_timeline_idx
  ON hr.employee_disciplinary_history(company_id,record_id,occurred_at DESC);
ALTER TABLE hr.employee_disciplinary_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_disciplinary_history_read ON hr.employee_disciplinary_history FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_disciplinary_history_append ON hr.employee_disciplinary_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());
