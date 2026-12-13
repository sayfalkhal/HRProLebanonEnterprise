ALTER TABLE hr.attendance_period_event
  ADD COLUMN sequence bigint GENERATED ALWAYS AS IDENTITY;
CREATE UNIQUE INDEX attendance_period_event_sequence_idx
  ON hr.attendance_period_event(company_id,period_id,sequence);
