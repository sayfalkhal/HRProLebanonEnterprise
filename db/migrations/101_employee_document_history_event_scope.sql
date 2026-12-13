ALTER POLICY employee_document_history_append
ON hr.employee_document_history
WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND user_id=hr.actor_id()
  AND (
    action='downloaded'
    OR (
      action IN ('uploaded','archived')
      AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    )
  )
);
