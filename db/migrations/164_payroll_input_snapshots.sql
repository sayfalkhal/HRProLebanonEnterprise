-- Keep the source inputs used by a payroll run so selective recalculation can
-- replay the same employee, contract, compensation, schedule, holiday, and
-- approved-leave policy values instead of silently reading newer source rows.
-- Existing payroll runs are intentionally not backfilled.
CREATE TABLE hr.payroll_run_input_snapshot (
  company_id uuid NOT NULL,
  run_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  snapshot_version smallint NOT NULL DEFAULT 1
    CHECK (snapshot_version = 1),
  inputs jsonb NOT NULL
    CHECK (jsonb_typeof(inputs) = 'object'),
  source_hash text NOT NULL
    CHECK (source_hash ~ '^[0-9a-f]{64}$'),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  captured_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, run_id, employee_id),
  FOREIGN KEY (company_id, run_id)
    REFERENCES hr.payroll_run(company_id, id),
  FOREIGN KEY (company_id, employee_id)
    REFERENCES hr.employee(company_id, id)
);

ALTER TABLE hr.payroll_run_input_snapshot ENABLE ROW LEVEL SECURITY;

CREATE POLICY payroll_run_input_snapshot_read
  ON hr.payroll_run_input_snapshot FOR SELECT
  USING (hr.can_access(company_id, 'employee.read_sensitive'));

CREATE POLICY payroll_run_input_snapshot_insert
  ON hr.payroll_run_input_snapshot FOR INSERT
  WITH CHECK (
    created_by = hr.actor_id()
    AND hr.can_access(company_id, 'employee.manage')
    AND hr.can_access(company_id, 'employee.read_sensitive')
  );

CREATE FUNCTION hr.validate_payroll_run_input_snapshot()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  run_status text;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
     OR nullif(current_setting('hr.operation_id', true), '') IS NULL THEN
    RAISE EXCEPTION 'payroll input snapshot requires the authenticated operation'
      USING ERRCODE = 'P0409';
  END IF;

  SELECT r.status INTO run_status
  FROM hr.payroll_run r
  WHERE r.company_id = NEW.company_id
    AND r.id = NEW.run_id
  FOR UPDATE;

  IF NOT FOUND OR run_status IS DISTINCT FROM 'attendance_import' THEN
    RAISE EXCEPTION 'payroll input snapshots are fixed at initial calculation'
      USING ERRCODE = 'P0409';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM hr.employee e
    WHERE e.company_id = NEW.company_id
      AND e.id = NEW.employee_id
      AND e.status = 'active'
      AND e.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'payroll input snapshot employee is outside the active company scope'
      USING ERRCODE = 'P0409';
  END IF;

  RETURN NEW;
END
$$;

CREATE TRIGGER payroll_run_input_snapshot_validate
  BEFORE INSERT ON hr.payroll_run_input_snapshot
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_run_input_snapshot();

CREATE FUNCTION hr.reject_payroll_run_input_snapshot_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'payroll run input snapshots are immutable'
    USING ERRCODE = 'P0409';
END
$$;

CREATE TRIGGER payroll_run_input_snapshot_immutable
  BEFORE UPDATE OR DELETE ON hr.payroll_run_input_snapshot
  FOR EACH ROW EXECUTE FUNCTION hr.reject_payroll_run_input_snapshot_mutation();

REVOKE ALL ON TABLE hr.payroll_run_input_snapshot FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.validate_payroll_run_input_snapshot() FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.reject_payroll_run_input_snapshot_mutation() FROM PUBLIC;

DO $$
DECLARE
  role_name name;
BEGIN
  FOR role_name IN
    SELECT rolname FROM pg_roles
    WHERE rolname IN ('hrpro_api', 'hr_dev_api')
  LOOP
    EXECUTE format(
      'GRANT SELECT, INSERT ON TABLE hr.payroll_run_input_snapshot TO %I',
      role_name
    );
    EXECUTE format(
      'REVOKE UPDATE, DELETE ON TABLE hr.payroll_run_input_snapshot FROM %I',
      role_name
    );
  END LOOP;
END
$$;
