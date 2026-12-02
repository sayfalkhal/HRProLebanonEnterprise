ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;
ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check
  CHECK (action IN ('created','updated','transferred','suspended','reactivated',
    'rehired','terminated','archived','compensation_changed','contract_added',
    'contract_status_changed','document_added','document_archived',
    'leave_requested','leave_status_changed'));

CREATE TABLE hr.employee_leave (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  leave_type text NOT NULL CHECK (leave_type IN
    ('annual','sick','unpaid','personal','other')),
  starts_on date NOT NULL,
  ends_on date NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN
    ('pending','approved','rejected')),
  payload_ciphertext bytea NOT NULL CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 8192),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (ends_on >= starts_on),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_leave_schedule_idx
  ON hr.employee_leave(company_id,employee_id,starts_on,ends_on)
  WHERE status IN ('pending','approved');
ALTER TABLE hr.employee_leave ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_leave_read ON hr.employee_leave FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_leave_create ON hr.employee_leave FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
CREATE POLICY employee_leave_decide ON hr.employee_leave FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'))
WITH CHECK (hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.employee_leave_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  leave_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  previous_status text CHECK (previous_status IS NULL OR previous_status IN
    ('pending','approved','rejected')),
  new_status text NOT NULL CHECK (new_status IN ('pending','approved','rejected')),
  version integer NOT NULL CHECK (version > 0),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,leave_id)
    REFERENCES hr.employee_leave(company_id,employee_id,id)
);
CREATE INDEX employee_leave_history_timeline_idx
  ON hr.employee_leave_history(company_id,leave_id,occurred_at DESC);
ALTER TABLE hr.employee_leave_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_leave_history_read ON hr.employee_leave_history FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_leave_history_append ON hr.employee_leave_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());
