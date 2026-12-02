ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;
ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check
  CHECK (action IN ('created','updated','transferred','suspended','reactivated',
    'rehired','terminated','archived','compensation_changed','contract_added',
    'contract_status_changed'));

ALTER TABLE hr.employee_contract
  ADD CONSTRAINT employee_contract_scope_unique UNIQUE(company_id,employee_id,id);

CREATE TABLE hr.employee_contract_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  contract_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  previous_status text CHECK (previous_status IS NULL OR previous_status IN ('draft','signed','terminated')),
  new_status text NOT NULL CHECK (new_status IN ('draft','signed','terminated')),
  version integer NOT NULL CHECK (version > 0),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,contract_id)
    REFERENCES hr.employee_contract(company_id,employee_id,id)
);
CREATE INDEX employee_contract_history_timeline_idx
  ON hr.employee_contract_history(company_id,contract_id,occurred_at DESC);
ALTER TABLE hr.employee_contract_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_contract_history_read ON hr.employee_contract_history FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_contract_history_append ON hr.employee_contract_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());

