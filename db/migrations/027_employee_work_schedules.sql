ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;
ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check
  CHECK (action IN (
    'created','updated','transferred','suspended','reactivated','rehired',
    'terminated','archived','compensation_changed','contract_added',
    'contract_status_changed','document_added','document_archived',
    'leave_requested','leave_status_changed','employee_promoted',
    'employee_schedule_changed'
  ));

CREATE TABLE hr.employee_work_schedule_change (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  id uuid NOT NULL,
  effective_from date NOT NULL,
  payload_ciphertext bytea NOT NULL
    CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 8192),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_work_schedule_timeline_idx
  ON hr.employee_work_schedule_change(
    company_id,employee_id,effective_from DESC,created_at DESC);
ALTER TABLE hr.employee_work_schedule_change ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_work_schedule_read
  ON hr.employee_work_schedule_change FOR SELECT USING (
    hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_work_schedule_append
  ON hr.employee_work_schedule_change FOR INSERT WITH CHECK (
    hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
    AND created_by=hr.actor_id());
