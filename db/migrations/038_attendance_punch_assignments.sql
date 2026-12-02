CREATE TABLE hr.attendance_punch_assignment (
  id uuid NOT NULL,
  company_id uuid NOT NULL,
  punch_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  reason_ciphertext bytea NOT NULL
    CHECK (octet_length(reason_ciphertext) BETWEEN 30 AND 4096),
  assigned_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,punch_id)
    REFERENCES hr.attendance_punch(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);
CREATE INDEX attendance_punch_assignment_latest_idx
  ON hr.attendance_punch_assignment(company_id,punch_id,created_at DESC,id DESC);
ALTER TABLE hr.attendance_punch_assignment ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_punch_assignment_read
  ON hr.attendance_punch_assignment FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_punch_assignment_insert
  ON hr.attendance_punch_assignment FOR INSERT
  WITH CHECK (
    assigned_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
  );
