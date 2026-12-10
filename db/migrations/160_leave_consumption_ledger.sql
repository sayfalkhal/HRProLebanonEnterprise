CREATE TABLE hr.employee_leave_consumption_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  leave_id uuid NOT NULL,
  event_type text NOT NULL CHECK (event_type IN ('consumption','reversal')),
  amount numeric NOT NULL CHECK (amount<>0 AND amount=trunc(amount,6)),
  unit text NOT NULL CHECK (unit IN ('days','hours')),
  effective_on date NOT NULL,
  operation_id uuid NOT NULL,
  reverses_id uuid,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  FOREIGN KEY(company_id,employee_id,leave_id)
    REFERENCES hr.employee_leave(company_id,employee_id,id),
  FOREIGN KEY(company_id,reverses_id)
    REFERENCES hr.employee_leave_consumption_ledger(company_id,id),
  CHECK (
    (event_type='consumption' AND amount>0 AND reverses_id IS NULL)
    OR (event_type='reversal' AND amount<0 AND reverses_id IS NOT NULL)
  )
);

CREATE UNIQUE INDEX employee_leave_consumption_one_per_request_idx
  ON hr.employee_leave_consumption_ledger(company_id,leave_id)
  WHERE event_type='consumption';
CREATE UNIQUE INDEX employee_leave_consumption_one_reversal_idx
  ON hr.employee_leave_consumption_ledger(company_id,reverses_id)
  WHERE event_type='reversal';
CREATE UNIQUE INDEX employee_leave_consumption_operation_idx
  ON hr.employee_leave_consumption_ledger(company_id,operation_id);
CREATE INDEX employee_leave_consumption_history_idx
  ON hr.employee_leave_consumption_ledger(company_id,employee_id,leave_id,created_at,id);

ALTER TABLE hr.employee_leave_consumption_ledger ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_leave_consumption_read
  ON hr.employee_leave_consumption_ledger FOR SELECT USING (
    hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage'))
  );
CREATE POLICY employee_leave_consumption_append
  ON hr.employee_leave_consumption_ledger FOR INSERT WITH CHECK (
    created_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive')
  );

-- Serialize leave consumption with payroll-period creation/edits and run closing.
-- Hash collisions only cause unrelated companies to wait; they cannot weaken
-- the closed-period check.
CREATE FUNCTION hr.lock_leave_consumption_payroll_scope()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  period_id uuid;
BEGIN
  IF TG_TABLE_NAME='payroll_run_transition' THEN
    -- Keep the run-row -> company-lock order used by a direct status update.
    SELECT r.period_id INTO period_id
    FROM hr.payroll_run r
    WHERE r.company_id=NEW.company_id AND r.id=NEW.run_id
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'payroll run unavailable for leave period lock'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  PERFORM pg_advisory_xact_lock(160048,hashtext(NEW.company_id::text));
  IF TG_TABLE_NAME='payroll_period' AND TG_OP='UPDATE'
      AND EXISTS (
        SELECT 1 FROM hr.payroll_run r
        WHERE r.company_id=OLD.company_id AND r.period_id=OLD.id
          AND r.status IN ('locked','paid','accounting_exported')
      ) THEN
    RAISE EXCEPTION 'closed payroll period dates are immutable'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.lock_leave_consumption_payroll_scope() FROM PUBLIC;
CREATE TRIGGER a_leave_consumption_scope_lock
  BEFORE INSERT ON hr.payroll_period
  FOR EACH ROW EXECUTE FUNCTION hr.lock_leave_consumption_payroll_scope();
CREATE TRIGGER a_leave_consumption_scope_lock_dates
  BEFORE UPDATE OF starts_on,ends_on ON hr.payroll_period
  FOR EACH ROW EXECUTE FUNCTION hr.lock_leave_consumption_payroll_scope();
CREATE TRIGGER a_leave_consumption_scope_lock
  BEFORE INSERT ON hr.payroll_run_transition
  FOR EACH ROW EXECUTE FUNCTION hr.lock_leave_consumption_payroll_scope();
CREATE TRIGGER a_leave_consumption_scope_lock
  BEFORE UPDATE OF status ON hr.payroll_run
  FOR EACH ROW EXECUTE FUNCTION hr.lock_leave_consumption_payroll_scope();

CREATE FUNCTION hr.guard_employee_leave_consumption_ledger()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  current_operation uuid;
  employee_archived timestamptz;
  request_status text;
  request_starts_on date;
  request_ends_on date;
  source_employee_id uuid;
  source_leave_id uuid;
  source_event_type text;
  source_amount numeric;
  source_unit text;
  source_effective_on date;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'leave consumption actor mismatch' USING ERRCODE='42501';
  END IF;
  current_operation := NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF current_operation IS NULL OR NEW.operation_id IS DISTINCT FROM current_operation THEN
    RAISE EXCEPTION 'leave consumption operation mismatch' USING ERRCODE='P0409';
  END IF;
  -- The same company-scoped transaction lock is taken when a payroll period
  -- is created/edited or a run transition is appended, including a lock/close.
  PERFORM pg_advisory_xact_lock(160048,hashtext(NEW.company_id::text));
  IF NOT hr.employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.manage')
      OR NOT hr.attendance_employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'leave consumption access denied' USING ERRCODE='42501';
  END IF;

  SELECT archived_at INTO employee_archived
  FROM hr.employee
  WHERE company_id=NEW.company_id AND id=NEW.employee_id
  FOR UPDATE;
  IF NOT FOUND OR employee_archived IS NOT NULL THEN
    RAISE EXCEPTION 'leave consumption employee unavailable' USING ERRCODE='P0409';
  END IF;

  SELECT status,starts_on,ends_on
    INTO request_status,request_starts_on,request_ends_on
  FROM hr.employee_leave
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
    AND id=NEW.leave_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'leave consumption request unavailable' USING ERRCODE='P0409';
  END IF;

  IF NEW.event_type='consumption' THEN
    IF request_status IS DISTINCT FROM 'approved'
        OR NEW.effective_on<request_starts_on
        OR NEW.effective_on>request_ends_on THEN
      RAISE EXCEPTION 'leave consumption requires an approved in-range request'
        USING ERRCODE='P0409';
    END IF;
    IF EXISTS (
      SELECT 1
      FROM hr.payroll_period p
      JOIN hr.payroll_run r
        ON r.company_id=p.company_id AND r.period_id=p.id
      WHERE p.company_id=NEW.company_id
        AND p.starts_on<=request_ends_on AND p.ends_on>=request_starts_on
        AND r.status IN ('locked','paid','accounting_exported')
    ) THEN
      RAISE EXCEPTION 'leave consumption overlaps a closed payroll period'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    IF request_status IS DISTINCT FROM 'cancelled' THEN
      RAISE EXCEPTION 'leave reversal requires an explicitly cancelled request'
        USING ERRCODE='P0409';
    END IF;
    SELECT employee_id,leave_id,event_type,amount,unit,effective_on
      INTO source_employee_id,source_leave_id,source_event_type,
        source_amount,source_unit,source_effective_on
    FROM hr.employee_leave_consumption_ledger
    WHERE company_id=NEW.company_id AND id=NEW.reverses_id
    FOR UPDATE;
    IF NOT FOUND OR source_event_type IS DISTINCT FROM 'consumption'
        OR source_employee_id IS DISTINCT FROM NEW.employee_id
        OR source_leave_id IS DISTINCT FROM NEW.leave_id
        OR NEW.amount IS DISTINCT FROM -source_amount
        OR NEW.unit IS DISTINCT FROM source_unit
        OR NEW.effective_on<source_effective_on THEN
      RAISE EXCEPTION 'leave reversal does not match its consumption'
        USING ERRCODE='P0409';
    END IF;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM hr.payroll_period p
    JOIN hr.payroll_run r
      ON r.company_id=p.company_id AND r.period_id=p.id
    WHERE p.company_id=NEW.company_id
      AND NEW.effective_on BETWEEN p.starts_on AND p.ends_on
      AND r.status IN ('locked','paid','accounting_exported')
  ) THEN
    RAISE EXCEPTION 'leave consumption entry falls in a closed payroll period'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_consumption_ledger() FROM PUBLIC;
CREATE TRIGGER employee_leave_consumption_ledger_guard
  BEFORE INSERT ON hr.employee_leave_consumption_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_consumption_ledger();

CREATE FUNCTION hr.reject_employee_leave_consumption_ledger_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'leave consumption history is append only'
    USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.reject_employee_leave_consumption_ledger_mutation()
  FROM PUBLIC;
CREATE TRIGGER employee_leave_consumption_ledger_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_leave_consumption_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.reject_employee_leave_consumption_ledger_mutation();

REVOKE UPDATE,DELETE ON hr.employee_leave_consumption_ledger FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_consumption_ledger TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_leave_consumption_ledger FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_consumption_ledger TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_leave_consumption_ledger FROM hr_dev_api';
  END IF;
END
$$;
