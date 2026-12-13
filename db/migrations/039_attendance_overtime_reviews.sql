CREATE TABLE hr.attendance_overtime_request (
  id uuid NOT NULL,
  company_id uuid NOT NULL REFERENCES hr.company(id),
  employee_id uuid NOT NULL,
  work_date date NOT NULL,
  potential_minutes integer NOT NULL CHECK (potential_minutes BETWEEN 1 AND 2880),
  requested_minutes integer NOT NULL CHECK (
    requested_minutes BETWEEN 1 AND potential_minutes
  ),
  reason_ciphertext bytea NOT NULL
    CHECK (octet_length(reason_ciphertext) BETWEEN 30 AND 4096),
  requested_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);
CREATE INDEX attendance_overtime_request_day_idx
  ON hr.attendance_overtime_request(company_id,employee_id,work_date,created_at DESC);
ALTER TABLE hr.attendance_overtime_request ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_overtime_request_read
  ON hr.attendance_overtime_request FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_overtime_request_insert
  ON hr.attendance_overtime_request FOR INSERT
  WITH CHECK (
    requested_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
  );

CREATE TABLE hr.attendance_overtime_decision (
  id uuid NOT NULL,
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  decision text NOT NULL CHECK (decision IN ('approved','rejected')),
  approved_minutes integer,
  reason_ciphertext bytea NOT NULL
    CHECK (octet_length(reason_ciphertext) BETWEEN 30 AND 4096),
  decided_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,request_id),
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.attendance_overtime_request(company_id,id),
  CHECK (
    (decision='approved' AND approved_minutes BETWEEN 1 AND 2880)
    OR (decision='rejected' AND approved_minutes IS NULL)
  )
);
CREATE INDEX attendance_overtime_decision_request_idx
  ON hr.attendance_overtime_decision(company_id,request_id,created_at DESC);
ALTER TABLE hr.attendance_overtime_decision ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_overtime_decision_read
  ON hr.attendance_overtime_decision FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_overtime_decision_insert
  ON hr.attendance_overtime_decision FOR INSERT
  WITH CHECK (
    decided_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
    AND EXISTS (
      SELECT 1 FROM hr.attendance_overtime_request r
      WHERE r.company_id=attendance_overtime_decision.company_id
        AND r.id=attendance_overtime_decision.request_id
        AND r.requested_by<>hr.actor_id()
    )
  );
