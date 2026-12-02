ALTER TABLE hr.attendance_company_holiday
  ADD COLUMN holiday_scope text NOT NULL DEFAULT 'company'
    CHECK (holiday_scope IN ('company','public_reference')),
  ADD COLUMN source_reference text NOT NULL DEFAULT ''
    CHECK (length(source_reference) <= 500);
ALTER TABLE hr.attendance_company_holiday
  ADD CONSTRAINT attendance_company_holiday_source_check
    CHECK (holiday_scope='company' OR length(trim(source_reference)) > 0);
