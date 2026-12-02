CREATE TABLE hr.attendance_night_window (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  effective_from date NOT NULL,
  start_minute smallint NOT NULL CHECK (start_minute BETWEEN 0 AND 1439),
  end_minute smallint NOT NULL CHECK (end_minute BETWEEN 0 AND 1439),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,effective_from),
  CHECK (start_minute <> end_minute)
);
CREATE INDEX attendance_night_window_effective_idx
  ON hr.attendance_night_window(company_id,effective_from DESC);
ALTER TABLE hr.attendance_night_window ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_night_window_read ON hr.attendance_night_window
  FOR SELECT USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_night_window_insert ON hr.attendance_night_window
  FOR INSERT WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
