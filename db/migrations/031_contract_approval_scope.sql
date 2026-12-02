DROP POLICY employee_contract_approval_version ON hr.employee;

DROP POLICY employee_history_append ON hr.employee_history;
CREATE POLICY employee_history_append ON hr.employee_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage') AND user_id=hr.actor_id());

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
