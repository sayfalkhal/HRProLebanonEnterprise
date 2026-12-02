DROP INDEX hr.attendance_company_holiday_active_date_idx;

CREATE UNIQUE INDEX attendance_company_holiday_active_scope_date_idx
  ON hr.attendance_company_holiday(company_id,holiday_on,holiday_scope)
  WHERE archived_at IS NULL;
