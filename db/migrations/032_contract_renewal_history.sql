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
    'contract_renewed'
  ));
