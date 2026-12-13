-- Durable scheduler state is separate from append-only attempt results.
-- This migration enables no adapter or physical-device execution.
ALTER TABLE hr.attendance_device
  ADD COLUMN retry_delays_seconds integer[] NOT NULL DEFAULT ARRAY[]::integer[]
    CHECK (cardinality(retry_delays_seconds) <= 4
      AND array_position(retry_delays_seconds,NULL) IS NULL
      AND 0 <= ALL(retry_delays_seconds)
      AND 604800 >= ALL(retry_delays_seconds));

CREATE TABLE hr.attendance_device_sync_run (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  device_id uuid NOT NULL,
  schedule_window timestamptz NOT NULL,
  scheduled_at timestamptz NOT NULL,
  retry_delays_seconds integer[] NOT NULL DEFAULT ARRAY[]::integer[]
    CHECK (cardinality(retry_delays_seconds) <= 4
      AND array_position(retry_delays_seconds,NULL) IS NULL
      AND 0 <= ALL(retry_delays_seconds)
      AND 604800 >= ALL(retry_delays_seconds)),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','leased','succeeded','failed')),
  attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
  next_attempt_at timestamptz,
  lease_token uuid,
  lease_expires_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,device_id,schedule_window),
  FOREIGN KEY(company_id,device_id)
    REFERENCES hr.attendance_device(company_id,id),
  CHECK ((lease_token IS NULL) = (lease_expires_at IS NULL)),
  CHECK ((status = 'leased') = (lease_token IS NOT NULL))
);
CREATE INDEX attendance_device_sync_run_due_idx
  ON hr.attendance_device_sync_run(company_id,device_id,
    COALESCE(next_attempt_at,scheduled_at),schedule_window)
  WHERE status IN ('pending','failed','leased');
ALTER TABLE hr.attendance_device_sync_run ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_device_sync_run_read
  ON hr.attendance_device_sync_run FOR SELECT
  USING (hr.attendance_device_has_access(company_id,device_id,
    'employee.read_sensitive'));
CREATE POLICY attendance_device_sync_run_insert
  ON hr.attendance_device_sync_run FOR INSERT
  WITH CHECK (hr.attendance_device_write_access(company_id,device_id,
    'employee.manage')
    AND hr.attendance_device_write_access(company_id,device_id,
      'employee.read_sensitive'));
CREATE POLICY attendance_device_sync_run_update
  ON hr.attendance_device_sync_run FOR UPDATE
  USING (hr.attendance_device_write_access(company_id,device_id,
    'employee.manage')
    AND hr.attendance_device_write_access(company_id,device_id,
      'employee.read_sensitive'))
  WITH CHECK (hr.attendance_device_write_access(company_id,device_id,
    'employee.manage')
    AND hr.attendance_device_write_access(company_id,device_id,
      'employee.read_sensitive'));

CREATE TABLE hr.attendance_device_sync_run_result (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  device_id uuid NOT NULL,
  run_id uuid NOT NULL,
  attempt_number integer NOT NULL CHECK (attempt_number > 0),
  outcome text NOT NULL CHECK (outcome IN ('success','failed','unsupported')),
  error_code text NOT NULL DEFAULT ''
    CHECK (error_code = '' OR error_code ~ '^[a-z][a-z0-9_]{0,63}$'),
  records_seen integer NOT NULL DEFAULT 0 CHECK (records_seen >= 0),
  records_imported integer NOT NULL DEFAULT 0 CHECK (records_imported >= 0),
  records_duplicates integer NOT NULL DEFAULT 0 CHECK (records_duplicates >= 0),
  records_unmapped integer NOT NULL DEFAULT 0 CHECK (records_unmapped >= 0),
  next_attempt_at timestamptz,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,run_id,attempt_number),
  FOREIGN KEY(company_id,device_id)
    REFERENCES hr.attendance_device(company_id,id),
  FOREIGN KEY(company_id,run_id)
    REFERENCES hr.attendance_device_sync_run(company_id,id),
  CHECK (outcome <> 'success' OR next_attempt_at IS NULL)
);
CREATE INDEX attendance_device_sync_run_result_latest_idx
  ON hr.attendance_device_sync_run_result(company_id,device_id,run_id,
    created_at DESC,id DESC);
ALTER TABLE hr.attendance_device_sync_run_result ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_device_sync_run_result_read
  ON hr.attendance_device_sync_run_result FOR SELECT
  USING (hr.attendance_device_has_access(company_id,device_id,
    'employee.read_sensitive'));
CREATE POLICY attendance_device_sync_run_result_insert
  ON hr.attendance_device_sync_run_result FOR INSERT
  WITH CHECK (actor_id = hr.actor_id()
    AND hr.attendance_device_write_access(company_id,device_id,
      'employee.manage')
    AND hr.attendance_device_write_access(company_id,device_id,
      'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.attendance_device_sync_run r
      WHERE r.company_id=attendance_device_sync_run_result.company_id
        AND r.device_id=attendance_device_sync_run_result.device_id
        AND r.id=attendance_device_sync_run_result.run_id));

CREATE FUNCTION hr.validate_attendance_device_sync_run_result()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM hr.attendance_device_sync_run r
    WHERE r.company_id=NEW.company_id AND r.device_id=NEW.device_id
      AND r.id=NEW.run_id AND r.status='leased'
      AND r.attempt_count=NEW.attempt_number) THEN
    RAISE EXCEPTION 'attendance device sync result has no matching lease'
      USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION hr.validate_attendance_device_sync_run_result()
  FROM PUBLIC;
CREATE TRIGGER attendance_device_sync_run_result_lease_guard
  BEFORE INSERT ON hr.attendance_device_sync_run_result
  FOR EACH ROW EXECUTE FUNCTION
    hr.validate_attendance_device_sync_run_result();

CREATE FUNCTION hr.guard_attendance_device_sync_run_result_append_only()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'attendance device sync results are append only'
    USING ERRCODE='42501';
END;
$$;
REVOKE ALL ON FUNCTION hr.guard_attendance_device_sync_run_result_append_only()
  FROM PUBLIC;
CREATE TRIGGER attendance_device_sync_run_result_append_only
  BEFORE UPDATE OR DELETE ON hr.attendance_device_sync_run_result
  FOR EACH ROW EXECUTE FUNCTION
    hr.guard_attendance_device_sync_run_result_append_only();

DO $$
DECLARE role_name text;
BEGIN
  FOREACH role_name IN ARRAY ARRAY['hrpro_api','hr_dev_api'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN
      EXECUTE format('GRANT UPDATE(retry_delays_seconds) ON hr.attendance_device TO %I',role_name);
      EXECUTE format('GRANT SELECT,INSERT ON hr.attendance_device_sync_run TO %I',role_name);
      EXECUTE format('GRANT UPDATE(status,attempt_count,next_attempt_at,lease_token,lease_expires_at,updated_at) ON hr.attendance_device_sync_run TO %I',role_name);
      EXECUTE format('GRANT SELECT,INSERT ON hr.attendance_device_sync_run_result TO %I',role_name);
    END IF;
  END LOOP;
END;
$$;
