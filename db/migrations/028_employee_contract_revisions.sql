ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;
ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check
  CHECK (action IN (
    'created','updated','transferred','suspended','reactivated','rehired',
    'terminated','archived','compensation_changed','contract_added',
    'contract_status_changed','document_added','document_archived',
    'leave_requested','leave_status_changed','employee_promoted',
    'employee_schedule_changed','contract_amended','contract_appendix_added'
  ));

ALTER TABLE hr.employee_contract_history
  ADD COLUMN event_type text NOT NULL DEFAULT 'status_changed'
    CHECK (event_type IN ('status_changed','amended','appendix_added'));

CREATE TABLE hr.employee_contract_revision (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  contract_id uuid NOT NULL,
  revision_no integer NOT NULL CHECK (revision_no > 0),
  revision_type text NOT NULL CHECK (revision_type IN ('original','amendment','appendix')),
  effective_on date NOT NULL,
  payload_ciphertext bytea NOT NULL CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 16384),
  summary_ciphertext bytea CHECK (summary_ciphertext IS NULL OR octet_length(summary_ciphertext) BETWEEN 30 AND 4096),
  contract_version integer NOT NULL CHECK (contract_version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,employee_id,contract_id,revision_no),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,contract_id)
    REFERENCES hr.employee_contract(company_id,employee_id,id)
);
CREATE INDEX employee_contract_revision_timeline_idx
  ON hr.employee_contract_revision(company_id,contract_id,revision_no DESC);
ALTER TABLE hr.employee_contract_revision ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_contract_revision_read
  ON hr.employee_contract_revision FOR SELECT USING (
    hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_contract_revision_append
  ON hr.employee_contract_revision FOR INSERT WITH CHECK (
    hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
    AND created_by=hr.actor_id());

INSERT INTO hr.employee_contract_revision(
  company_id,employee_id,contract_id,revision_no,revision_type,effective_on,
  payload_ciphertext,contract_version,created_by,recorded_at)
SELECT company_id,employee_id,id,1,'original',starts_on,
  payload_ciphertext,1,created_by,created_at
FROM hr.employee_contract;
