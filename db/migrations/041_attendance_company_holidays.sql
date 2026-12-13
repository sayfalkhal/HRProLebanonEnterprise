CREATE TABLE hr.attendance_company_holiday (
  id uuid NOT NULL,
  company_id uuid NOT NULL REFERENCES hr.company(id),
  holiday_on date NOT NULL,
  name_ar text NOT NULL DEFAULT '' CHECK (length(name_ar) <= 120),
  name_en text NOT NULL DEFAULT '' CHECK (length(name_en) <= 120),
  name_fr text NOT NULL DEFAULT '' CHECK (length(name_fr) <= 120),
  work_required boolean NOT NULL DEFAULT false,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  archived_at timestamptz,
  PRIMARY KEY(company_id,id),
  CHECK (length(trim(name_ar)) > 0 OR length(trim(name_en)) > 0 OR
    length(trim(name_fr)) > 0)
);
CREATE UNIQUE INDEX attendance_company_holiday_active_date_idx
  ON hr.attendance_company_holiday(company_id,holiday_on)
  WHERE archived_at IS NULL;
CREATE INDEX attendance_company_holiday_date_idx
  ON hr.attendance_company_holiday(company_id,holiday_on)
  WHERE archived_at IS NULL;
ALTER TABLE hr.attendance_company_holiday ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_company_holiday_read
  ON hr.attendance_company_holiday FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_company_holiday_insert
  ON hr.attendance_company_holiday FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_company_holiday_archive
  ON hr.attendance_company_holiday FOR UPDATE
  USING (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'))
  WITH CHECK (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
