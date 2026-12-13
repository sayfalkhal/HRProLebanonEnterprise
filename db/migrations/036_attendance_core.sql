CREATE TABLE hr.attendance_device (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  name text NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),
  manufacturer text NOT NULL CHECK (manufacturer IN ('zkteco','fingertec','suprema','generic')),
  model text NOT NULL DEFAULT '' CHECK (length(model) <= 120),
  serial_number text NOT NULL DEFAULT '' CHECK (length(serial_number) <= 120),
  host inet,
  port integer CHECK (port BETWEEN 1 AND 65535),
  branch_id uuid,
  adapter_version text NOT NULL DEFAULT 'unconfigured',
  settings_ciphertext bytea,
  automatic_sync boolean NOT NULL DEFAULT false,
  sync_interval_minutes integer NOT NULL DEFAULT 15
    CHECK (sync_interval_minutes BETWEEN 1 AND 1440),
  last_sync_at timestamptz,
  archived_at timestamptz,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  CHECK ((host IS NULL) = (port IS NULL))
);
CREATE INDEX attendance_device_active_idx ON hr.attendance_device(company_id,name)
  WHERE archived_at IS NULL;
ALTER TABLE hr.attendance_device ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_device_read ON hr.attendance_device FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_device_insert ON hr.attendance_device FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_device_update ON hr.attendance_device FOR UPDATE
  USING (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'))
  WITH CHECK (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.attendance_employee_mapping (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  device_id uuid NOT NULL,
  external_user_id text NOT NULL CHECK (length(trim(external_user_id)) BETWEEN 1 AND 160),
  employee_id uuid NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,device_id,external_user_id),
  FOREIGN KEY(company_id,device_id) REFERENCES hr.attendance_device(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
ALTER TABLE hr.attendance_employee_mapping ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_mapping_read ON hr.attendance_employee_mapping FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_mapping_insert ON hr.attendance_employee_mapping FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.attendance_punch (
  id uuid NOT NULL,
  company_id uuid NOT NULL REFERENCES hr.company(id),
  employee_id uuid,
  device_id uuid,
  occurred_at timestamptz NOT NULL,
  direction text NOT NULL CHECK (direction IN ('in','out','break_start','break_end','unknown')),
  source text NOT NULL CHECK (source IN ('manual','csv','excel','device')),
  source_key text,
  payload_ciphertext bytea NOT NULL CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 16384),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,device_id) REFERENCES hr.attendance_device(company_id,id),
  CHECK (source_key IS NULL OR length(source_key) BETWEEN 1 AND 200)
);
CREATE UNIQUE INDEX attendance_punch_source_key_idx
  ON hr.attendance_punch(company_id,source,source_key)
  WHERE source_key IS NOT NULL;
CREATE INDEX attendance_punch_employee_time_idx
  ON hr.attendance_punch(company_id,employee_id,occurred_at,id);
CREATE INDEX attendance_punch_unmapped_time_idx
  ON hr.attendance_punch(company_id,occurred_at,id) WHERE employee_id IS NULL;
ALTER TABLE hr.attendance_punch ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_punch_read ON hr.attendance_punch FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_punch_insert ON hr.attendance_punch FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.attendance_correction (
  id uuid NOT NULL,
  company_id uuid NOT NULL,
  punch_id uuid NOT NULL,
  proposed_at timestamptz NOT NULL,
  proposed_direction text NOT NULL CHECK (proposed_direction IN ('in','out','break_start','break_end','unknown')),
  reason_ciphertext bytea NOT NULL CHECK (octet_length(reason_ciphertext) BETWEEN 30 AND 4096),
  requested_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,punch_id) REFERENCES hr.attendance_punch(company_id,id)
);
CREATE INDEX attendance_correction_punch_idx
  ON hr.attendance_correction(company_id,punch_id,created_at DESC);
ALTER TABLE hr.attendance_correction ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_correction_read ON hr.attendance_correction FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_correction_insert ON hr.attendance_correction FOR INSERT
  WITH CHECK (requested_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.attendance_correction_decision (
  id uuid NOT NULL,
  company_id uuid NOT NULL,
  correction_id uuid NOT NULL,
  decision text NOT NULL CHECK (decision IN ('approved','rejected')),
  decided_by uuid NOT NULL REFERENCES hr.app_user(id),
  reason_ciphertext bytea NOT NULL CHECK (octet_length(reason_ciphertext) BETWEEN 30 AND 4096),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,correction_id),
  FOREIGN KEY(company_id,correction_id) REFERENCES hr.attendance_correction(company_id,id)
);
ALTER TABLE hr.attendance_correction_decision ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_correction_decision_read ON hr.attendance_correction_decision FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_correction_decision_insert ON hr.attendance_correction_decision FOR INSERT
  WITH CHECK (decided_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.attendance_period (
  id uuid NOT NULL,
  company_id uuid NOT NULL REFERENCES hr.company(id),
  starts_on date NOT NULL,
  ends_on date NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,starts_on,ends_on),
  CHECK (ends_on >= starts_on AND ends_on - starts_on <= 62)
);
CREATE TABLE hr.attendance_period_event (
  id uuid NOT NULL,
  company_id uuid NOT NULL,
  period_id uuid NOT NULL,
  event text NOT NULL CHECK (event IN ('submitted','approved','rejected','closed','reopened')),
  reason_ciphertext bytea NOT NULL CHECK (octet_length(reason_ciphertext) BETWEEN 30 AND 4096),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,period_id) REFERENCES hr.attendance_period(company_id,id)
);
CREATE INDEX attendance_period_event_latest_idx
  ON hr.attendance_period_event(company_id,period_id,created_at DESC,id DESC);
ALTER TABLE hr.attendance_period ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.attendance_period_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_period_read ON hr.attendance_period FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_period_insert ON hr.attendance_period FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_period_event_read ON hr.attendance_period_event FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_period_event_insert ON hr.attendance_period_event FOR INSERT
  WITH CHECK (actor_id=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.attendance_device_log (
  id uuid NOT NULL,
  company_id uuid NOT NULL,
  device_id uuid NOT NULL,
  operation text NOT NULL CHECK (operation IN ('test_connection','manual_sync','automatic_sync')),
  outcome text NOT NULL CHECK (outcome IN ('success','failed','unsupported')),
  records_seen integer NOT NULL DEFAULT 0 CHECK (records_seen >= 0),
  records_imported integer NOT NULL DEFAULT 0 CHECK (records_imported >= 0),
  error_code text NOT NULL DEFAULT '' CHECK (length(error_code) <= 100),
  detail_ciphertext bytea NOT NULL CHECK (octet_length(detail_ciphertext) BETWEEN 30 AND 4096),
  actor_id uuid REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,device_id) REFERENCES hr.attendance_device(company_id,id)
);
ALTER TABLE hr.attendance_device_log ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_device_log_read ON hr.attendance_device_log FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_device_log_insert ON hr.attendance_device_log FOR INSERT
  WITH CHECK (actor_id IS NOT DISTINCT FROM hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
