ALTER TABLE hr.attendance_device
  ADD COLUMN connection_timeout_ms integer NOT NULL DEFAULT 3000
    CHECK (connection_timeout_ms BETWEEN 500 AND 15000),
  ADD COLUMN communication_settings_updated_at timestamptz NOT NULL DEFAULT now();
