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
      USING ERRCODE='23514';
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
    OR (NEW.from_status IN ('calculation','validation')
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
