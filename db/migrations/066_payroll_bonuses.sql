ALTER TABLE hr.payroll_run_line
  DROP CONSTRAINT payroll_run_line_source_kind_check;
ALTER TABLE hr.payroll_run_line
  ADD CONSTRAINT payroll_run_line_source_kind_check
  CHECK (source_kind IN (
    'contract','leave','attendance','commission','compensation',
    'night_policy','bonus'
  ));

CREATE TABLE hr.payroll_run_bonus (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  run_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  amount_minor bigint NOT NULL CHECK (amount_minor > 0),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 500),
  entered_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,operation_id,id),
  FOREIGN KEY(company_id,run_id) REFERENCES hr.payroll_run(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX payroll_run_bonus_employee_idx
  ON hr.payroll_run_bonus(company_id,run_id,employee_id,created_at,id);

ALTER TABLE hr.payroll_run_bonus ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_run_bonus_read ON hr.payroll_run_bonus FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_bonus_insert ON hr.payroll_run_bonus FOR INSERT
  WITH CHECK (entered_by=hr.actor_id()
    AND operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE FUNCTION hr.validate_payroll_run_bonus()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE run_status text;
BEGIN
  IF NEW.entered_by IS DISTINCT FROM hr.actor_id()
     OR NEW.operation_id IS DISTINCT FROM
       nullif(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'bonus requires the authenticated operation'
      USING ERRCODE='P0409';
  END IF;
  SELECT r.status INTO run_status
  FROM hr.payroll_run r
  WHERE r.company_id=NEW.company_id AND r.id=NEW.run_id
  FOR UPDATE;
  IF run_status IS DISTINCT FROM 'attendance_import' THEN
    RAISE EXCEPTION 'bonuses can only be added before payroll calculation'
      USING ERRCODE='P0409';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM hr.payroll_run_attendance a
    WHERE a.company_id=NEW.company_id AND a.run_id=NEW.run_id
      AND a.employee_id=NEW.employee_id
  ) THEN
    RAISE EXCEPTION 'bonus employee must be present in the imported payroll snapshot'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER payroll_run_bonus_validate
  BEFORE INSERT ON hr.payroll_run_bonus
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_run_bonus();

REVOKE UPDATE, DELETE ON hr.payroll_run_bonus FROM PUBLIC;
