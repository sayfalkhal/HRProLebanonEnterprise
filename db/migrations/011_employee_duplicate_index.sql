CREATE TABLE hr.employee_private_index (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  index_type text NOT NULL CHECK (index_type='email'),
  fingerprint text NOT NULL CHECK (fingerprint ~ '^[A-Za-z0-9_-]{43}$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,employee_id,index_type),
  UNIQUE(company_id,index_type,fingerprint),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
ALTER TABLE hr.employee_private_index ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_private_index_read ON hr.employee_private_index FOR SELECT USING (
  hr.can_access(company_id,'employee.manage'));
CREATE POLICY employee_private_index_create ON hr.employee_private_index FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_private_index_remove ON hr.employee_private_index FOR DELETE USING (
  hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
