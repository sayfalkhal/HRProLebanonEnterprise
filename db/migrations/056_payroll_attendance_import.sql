CREATE TABLE hr.payroll_run_attendance (
  company_id uuid NOT NULL,
  run_id uuid NOT NULL,
  attendance_period_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  employee_no_snapshot text NOT NULL CHECK (
    length(btrim(employee_no_snapshot)) BETWEEN 1 AND 32),
  totals jsonb NOT NULL CHECK (jsonb_typeof(totals)='object'),
  imported_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  imported_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,run_id,employee_id),
  FOREIGN KEY(company_id,run_id) REFERENCES hr.payroll_run(company_id,id),
  FOREIGN KEY(company_id,attendance_period_id)
    REFERENCES hr.attendance_period(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);

CREATE INDEX payroll_run_attendance_period_idx
  ON hr.payroll_run_attendance(company_id,attendance_period_id,employee_id);

ALTER TABLE hr.payroll_run_attendance ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_run_attendance_read ON hr.payroll_run_attendance FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_attendance_insert ON hr.payroll_run_attendance FOR INSERT
  WITH CHECK (imported_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE FUNCTION hr.validate_payroll_run_attendance_import()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  run_status text;
  payroll_starts date;
  payroll_ends date;
  attendance_starts date;
  attendance_ends date;
  attendance_status text;
  existing_period uuid;
  existing_operation uuid;
BEGIN
  IF NEW.imported_by IS DISTINCT FROM hr.actor_id()
     OR NEW.operation_id IS DISTINCT FROM
       nullif(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'attendance import requires the authenticated operation'
      USING ERRCODE='P0409';
  END IF;

  SELECT r.status,p.starts_on,p.ends_on INTO run_status,payroll_starts,payroll_ends
  FROM hr.payroll_run r JOIN hr.payroll_period p
    ON p.company_id=r.company_id AND p.id=r.period_id
  WHERE r.company_id=NEW.company_id AND r.id=NEW.run_id
  FOR UPDATE OF r;
  SELECT starts_on,ends_on INTO attendance_starts,attendance_ends
  FROM hr.attendance_period
  WHERE company_id=NEW.company_id AND id=NEW.attendance_period_id;
  SELECT event INTO attendance_status
  FROM hr.attendance_period_event
  WHERE company_id=NEW.company_id AND period_id=NEW.attendance_period_id
  ORDER BY sequence DESC LIMIT 1;
  IF run_status IS DISTINCT FROM 'draft'
     OR attendance_status IS DISTINCT FROM 'closed'
     OR payroll_starts IS DISTINCT FROM attendance_starts
     OR payroll_ends IS DISTINCT FROM attendance_ends THEN
    RAISE EXCEPTION 'attendance period is not closed for this payroll period'
      USING ERRCODE='P0409';
  END IF;

  SELECT attendance_period_id,operation_id
    INTO existing_period,existing_operation
  FROM hr.payroll_run_attendance
  WHERE company_id=NEW.company_id AND run_id=NEW.run_id
  LIMIT 1;
  IF FOUND AND (existing_period IS DISTINCT FROM NEW.attendance_period_id
      OR existing_operation IS DISTINCT FROM NEW.operation_id) THEN
    RAISE EXCEPTION 'payroll attendance import is already fixed'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER payroll_run_attendance_import_validate
  BEFORE INSERT ON hr.payroll_run_attendance
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_run_attendance_import();

CREATE OR REPLACE FUNCTION hr.validate_payroll_run_transition()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  current_status text;
  run_creator uuid;
  reviewer uuid;
  line_count bigint;
  issue_count bigint;
  imported_count bigint;
  active_count bigint;
BEGIN
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id()
     OR NEW.operation_id IS DISTINCT FROM
       nullif(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'payroll transition requires the authenticated operation'
      USING ERRCODE='P0409';
  END IF;

  SELECT status,created_by INTO current_status,run_creator
  FROM hr.payroll_run
  WHERE company_id=NEW.company_id AND id=NEW.run_id
  FOR UPDATE;
  IF NOT FOUND OR current_status IS DISTINCT FROM NEW.from_status THEN
    RAISE EXCEPTION 'payroll transition source status changed'
      USING ERRCODE='P0409';
  END IF;

  IF NOT (
    (NEW.from_status='draft' AND NEW.to_status='attendance_import')
    OR (NEW.from_status='attendance_import'
      AND NEW.to_status IN ('calculation','validation'))
    OR (NEW.from_status='calculation' AND NEW.to_status='review')
    OR (NEW.from_status='review' AND NEW.to_status='approval')
    OR (NEW.from_status='approval' AND NEW.to_status='locked')
    OR (NEW.from_status='locked' AND NEW.to_status='paid')
    OR (NEW.from_status='paid' AND NEW.to_status='accounting_exported')
  ) THEN
    RAISE EXCEPTION 'invalid payroll status transition'
      USING ERRCODE='P0409';
  END IF;

  SELECT count(*) INTO imported_count
  FROM hr.payroll_run_attendance
  WHERE company_id=NEW.company_id AND run_id=NEW.run_id;
  SELECT count(*) INTO active_count
  FROM hr.employee e JOIN hr.payroll_run r ON r.company_id=e.company_id
  WHERE r.company_id=NEW.company_id AND r.id=NEW.run_id
    AND e.status='active' AND e.archived_at IS NULL;
  IF NEW.to_status='attendance_import' AND
     (imported_count=0 OR imported_count<>active_count OR EXISTS (
       SELECT 1 FROM hr.employee e JOIN hr.payroll_run r
         ON r.company_id=e.company_id
       WHERE r.company_id=NEW.company_id AND r.id=NEW.run_id
         AND e.status='active' AND e.archived_at IS NULL
         AND NOT EXISTS (
           SELECT 1 FROM hr.payroll_run_attendance a
           WHERE a.company_id=e.company_id AND a.run_id=NEW.run_id
             AND a.employee_id=e.id))) THEN
    RAISE EXCEPTION 'attendance import does not cover active employees'
      USING ERRCODE='P0409';
  END IF;
  SELECT count(*) INTO line_count FROM hr.payroll_run_line
  WHERE company_id=NEW.company_id AND run_id=NEW.run_id;
  SELECT count(*) INTO issue_count FROM hr.payroll_run_issue
  WHERE company_id=NEW.company_id AND run_id=NEW.run_id;
  IF NEW.to_status='calculation' AND (line_count=0 OR issue_count<>0) THEN
    RAISE EXCEPTION 'payroll calculation is not clean'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.to_status='validation' AND issue_count=0 THEN
    RAISE EXCEPTION 'payroll validation requires blocking issues'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.to_status='review' AND (line_count=0 OR issue_count<>0) THEN
    RAISE EXCEPTION 'payroll run is not ready for review'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.to_status='approval' THEN
    SELECT actor_id INTO reviewer
    FROM hr.payroll_run_transition
    WHERE company_id=NEW.company_id AND run_id=NEW.run_id
      AND to_status='review'
    ORDER BY transition_no DESC LIMIT 1;
    IF NEW.actor_id=run_creator OR reviewer IS NULL
       OR NEW.actor_id=reviewer THEN
      RAISE EXCEPTION 'payroll approval requires an independent approver'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  IF NEW.to_status='locked' AND NOT EXISTS (
    SELECT 1 FROM hr.payroll_run_transition
    WHERE company_id=NEW.company_id AND run_id=NEW.run_id
      AND to_status='approval'
  ) THEN
    RAISE EXCEPTION 'payroll run cannot lock before approval'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
