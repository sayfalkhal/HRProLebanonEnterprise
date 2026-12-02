ALTER TABLE hr.employee_document
  ADD COLUMN leave_id uuid;

ALTER TABLE hr.employee_document
  ADD CONSTRAINT employee_document_leave_scope_fk
  FOREIGN KEY(company_id,employee_id,leave_id)
  REFERENCES hr.employee_leave(company_id,employee_id,id);

ALTER TABLE hr.employee_document
  ADD CONSTRAINT employee_document_contract_leave_exclusive
  CHECK (contract_id IS NULL OR leave_id IS NULL);

CREATE INDEX employee_leave_attachment_idx
  ON hr.employee_document(company_id,employee_id,leave_id,created_at DESC)
  WHERE archived_at IS NULL AND leave_id IS NOT NULL;
