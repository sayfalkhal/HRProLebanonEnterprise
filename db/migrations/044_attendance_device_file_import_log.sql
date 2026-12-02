ALTER TABLE hr.attendance_device_log
  DROP CONSTRAINT attendance_device_log_operation_check,
  ADD CONSTRAINT attendance_device_log_operation_check
    CHECK (operation IN (
      'test_connection','manual_sync','automatic_sync','manual_import'
    )),
  ADD COLUMN records_duplicates integer NOT NULL DEFAULT 0
    CHECK (records_duplicates >= 0),
  ADD COLUMN records_unmapped integer NOT NULL DEFAULT 0
    CHECK (records_unmapped >= 0);
