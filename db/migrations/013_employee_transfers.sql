ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;

ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check
  CHECK (action IN (
    'created',
    'updated',
    'transferred',
    'suspended',
    'reactivated',
    'rehired',
    'terminated',
    'archived',
    'compensation_changed'
  ));
