ALTER TABLE hr.employee_work_schedule_change
  ADD COLUMN override_kind text
  CHECK (override_kind IN ('work','rest','inherit'));

CREATE INDEX employee_work_schedule_override_timeline_idx
  ON hr.employee_work_schedule_change(
    company_id,employee_id,effective_from DESC,created_at DESC,id DESC)
  WHERE override_kind IS NOT NULL;
