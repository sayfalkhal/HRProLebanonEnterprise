CREATE TABLE hr.employee_asset (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  asset_type text NOT NULL CHECK (asset_type IN
    ('equipment','accessory','uniform','other')),
  assigned_on date NOT NULL,
  expected_return_on date,
  status text NOT NULL DEFAULT 'assigned' CHECK
    (status IN ('assigned','returned','lost','damaged')),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 16384),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (expected_return_on IS NULL OR expected_return_on >= assigned_on),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_asset_employee_idx
  ON hr.employee_asset(company_id,employee_id,created_at DESC);
CREATE INDEX employee_asset_status_idx
  ON hr.employee_asset(company_id,status,expected_return_on)
  WHERE status='assigned';
ALTER TABLE hr.employee_asset ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_asset_read ON hr.employee_asset FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_asset_create ON hr.employee_asset FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
CREATE POLICY employee_asset_update ON hr.employee_asset FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'))
WITH CHECK (hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.employee_asset_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  asset_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  action text NOT NULL CHECK
    (action IN ('assigned','returned','lost','damaged')),
  version integer NOT NULL CHECK (version > 0),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 4096),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,asset_id)
    REFERENCES hr.employee_asset(company_id,employee_id,id)
);
CREATE INDEX employee_asset_history_timeline_idx
  ON hr.employee_asset_history(company_id,asset_id,occurred_at DESC);
ALTER TABLE hr.employee_asset_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_asset_history_read ON hr.employee_asset_history FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_asset_history_append ON hr.employee_asset_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());
