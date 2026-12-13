ALTER TABLE hr.employee_contract
  ADD COLUMN renewal_of uuid;
ALTER TABLE hr.employee_contract
  ADD CONSTRAINT employee_contract_renewal_scope_fk
    FOREIGN KEY(company_id,employee_id,renewal_of)
    REFERENCES hr.employee_contract(company_id,employee_id,id);
ALTER TABLE hr.employee_contract
  ADD CONSTRAINT employee_contract_one_renewal_per_contract
    UNIQUE(company_id,employee_id,renewal_of);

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
