ALTER TABLE hr.employee_document
  ADD COLUMN contract_id uuid,
  ADD COLUMN contract_version integer;
ALTER TABLE hr.employee_document
  ADD CONSTRAINT employee_document_contract_version_pair
    CHECK ((contract_id IS NULL) = (contract_version IS NULL)),
  ADD CONSTRAINT employee_document_contract_version_positive
    CHECK (contract_version IS NULL OR contract_version > 0),
  ADD CONSTRAINT employee_document_contract_scope_fk
    FOREIGN KEY(company_id,employee_id,contract_id)
    REFERENCES hr.employee_contract(company_id,employee_id,id);
CREATE INDEX employee_contract_signed_document_idx
  ON hr.employee_document(company_id,employee_id,contract_id,contract_version,created_at DESC)
  WHERE contract_id IS NOT NULL AND archived_at IS NULL;
