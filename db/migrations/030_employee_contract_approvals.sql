ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;
ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check
  CHECK (action IN (
    'created','updated','transferred','suspended','reactivated','rehired',
    'terminated','archived','compensation_changed','contract_added',
    'contract_status_changed','document_added','document_archived',
    'leave_requested','leave_status_changed','employee_promoted',
    'employee_schedule_changed','contract_amended','contract_appendix_added',
    'contract_approval_changed'
  ));

CREATE TABLE hr.employee_contract_approval_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  contract_id uuid NOT NULL,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  event_type text NOT NULL CHECK (event_type IN
    ('submitted','approved','rejected','withdrawn')),
  contract_version integer NOT NULL CHECK (contract_version > 0),
  note_ciphertext bytea CHECK (
    note_ciphertext IS NULL OR octet_length(note_ciphertext) BETWEEN 30 AND 4096),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,contract_id)
    REFERENCES hr.employee_contract(company_id,employee_id,id)
);
CREATE INDEX employee_contract_approval_timeline_idx
  ON hr.employee_contract_approval_event(company_id,contract_id,id DESC);

CREATE POLICY employee_contract_approval_version
  ON hr.employee FOR UPDATE USING (
    hr.can_access(company_id,'employee.contract.approve')
    AND hr.can_access(company_id,'employee.read_sensitive'))
  WITH CHECK (
    hr.can_access(company_id,'employee.contract.approve')
    AND hr.can_access(company_id,'employee.read_sensitive'));
DROP POLICY employee_history_append ON hr.employee_history;
CREATE POLICY employee_history_append ON hr.employee_history FOR INSERT WITH CHECK (
  user_id=hr.actor_id()
  AND (hr.can_access(company_id,'employee.manage')
    OR (action='contract_approval_changed'
      AND hr.can_access(company_id,'employee.contract.approve')
      AND hr.can_access(company_id,'employee.read_sensitive'))));

ALTER TABLE hr.employee_contract_approval_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_contract_approval_read
  ON hr.employee_contract_approval_event FOR SELECT USING (
    hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_contract_approval_append
  ON hr.employee_contract_approval_event FOR INSERT WITH CHECK (
    actor_id=hr.actor_id()
    AND hr.can_access(company_id,'employee.read_sensitive')
    AND ((event_type IN ('submitted','withdrawn')
          AND hr.can_access(company_id,'employee.manage'))
      OR (event_type IN ('approved','rejected')
          AND hr.can_access(company_id,'employee.contract.approve')))
  );

CREATE FUNCTION hr.seed_administrator_contract_approval()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.role_code='administrator' THEN
    INSERT INTO hr.role_permission(company_id,role_code,permission)
      VALUES(NEW.company_id,NEW.role_code,'employee.contract.approve')
      ON CONFLICT DO NOTHING;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.seed_administrator_contract_approval() FROM PUBLIC;
CREATE TRIGGER company_role_contract_approval_seed
  AFTER INSERT ON hr.company_role
  FOR EACH ROW EXECUTE FUNCTION hr.seed_administrator_contract_approval();
INSERT INTO hr.role_permission(company_id,role_code,permission)
  SELECT company_id,role_code,'employee.contract.approve'
  FROM hr.company_role WHERE role_code='administrator'
  ON CONFLICT DO NOTHING;
