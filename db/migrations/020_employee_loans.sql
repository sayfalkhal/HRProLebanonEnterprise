CREATE TABLE hr.employee_loan (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  loan_type text NOT NULL CHECK (loan_type IN ('advance','loan')),
  currency text NOT NULL CHECK (currency IN ('LBP','USD')),
  status text NOT NULL DEFAULT 'pending' CHECK
    (status IN ('pending','approved','rejected','paid')),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 65536),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_loan_employee_idx
  ON hr.employee_loan(company_id,employee_id,created_at DESC);
CREATE INDEX employee_loan_status_idx
  ON hr.employee_loan(company_id,status,created_at DESC);
ALTER TABLE hr.employee_loan ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_loan_read ON hr.employee_loan FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_loan_create ON hr.employee_loan FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
CREATE POLICY employee_loan_update ON hr.employee_loan FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'))
WITH CHECK (hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.employee_loan_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  loan_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  action text NOT NULL CHECK
    (action IN ('requested','approved','rejected','payment_recorded','paid')),
  version integer NOT NULL CHECK (version > 0),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 8192),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,loan_id)
    REFERENCES hr.employee_loan(company_id,employee_id,id)
);
CREATE INDEX employee_loan_history_timeline_idx
  ON hr.employee_loan_history(company_id,loan_id,occurred_at DESC);
ALTER TABLE hr.employee_loan_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_loan_history_read ON hr.employee_loan_history FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_loan_history_append ON hr.employee_loan_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());
