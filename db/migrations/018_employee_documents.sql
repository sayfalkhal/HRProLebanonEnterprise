ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;
ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check
  CHECK (action IN ('created','updated','transferred','suspended','reactivated',
    'rehired','terminated','archived','compensation_changed','contract_added',
    'contract_status_changed','document_added','document_archived'));

CREATE TABLE hr.employee_document (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  expires_on date,
  payload_ciphertext bytea NOT NULL
    CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 16777216),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  archived_at timestamptz,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_document_expiry_idx
  ON hr.employee_document(company_id,expires_on)
  WHERE archived_at IS NULL AND expires_on IS NOT NULL;
CREATE INDEX employee_document_employee_idx
  ON hr.employee_document(company_id,employee_id,created_at DESC);
ALTER TABLE hr.employee_document ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_document_read ON hr.employee_document FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_document_append ON hr.employee_document FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
CREATE POLICY employee_document_archive ON hr.employee_document FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'))
WITH CHECK (hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.employee_document_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  document_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  action text NOT NULL CHECK (action IN ('uploaded','downloaded','archived')),
  version integer NOT NULL CHECK (version > 0),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,document_id)
    REFERENCES hr.employee_document(company_id,employee_id,id)
);
CREATE INDEX employee_document_history_timeline_idx
  ON hr.employee_document_history(company_id,document_id,occurred_at DESC);
ALTER TABLE hr.employee_document_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_document_history_read ON hr.employee_document_history FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_document_history_append ON hr.employee_document_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.read_sensitive') AND user_id=hr.actor_id());

