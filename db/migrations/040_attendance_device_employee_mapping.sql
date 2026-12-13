CREATE TABLE hr.attendance_device_employee_mapping (
  id uuid NOT NULL,
  company_id uuid NOT NULL,
  device_id uuid NOT NULL,
  external_user_fingerprint bytea NOT NULL
    CHECK (octet_length(external_user_fingerprint)=32),
  external_user_ciphertext bytea NOT NULL
    CHECK (octet_length(external_user_ciphertext) BETWEEN 30 AND 4096),
  employee_id uuid NOT NULL,
  mapped_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,device_id)
    REFERENCES hr.attendance_device(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);
CREATE INDEX attendance_device_employee_mapping_latest_idx
  ON hr.attendance_device_employee_mapping(
    company_id,device_id,external_user_fingerprint,created_at DESC,id DESC
  );
ALTER TABLE hr.attendance_device_employee_mapping ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_device_employee_mapping_read
  ON hr.attendance_device_employee_mapping FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_device_employee_mapping_insert
  ON hr.attendance_device_employee_mapping FOR INSERT
  WITH CHECK (
    mapped_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
  );
