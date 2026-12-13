ALTER TABLE hr.payroll_run
  ADD COLUMN retry_of_run_id uuid;

ALTER TABLE hr.payroll_run
  ADD CONSTRAINT payroll_run_retry_of_run_fk
  FOREIGN KEY(company_id,retry_of_run_id)
  REFERENCES hr.payroll_run(company_id,id);

CREATE UNIQUE INDEX payroll_run_one_validation_retry_idx
  ON hr.payroll_run(company_id,retry_of_run_id)
  WHERE retry_of_run_id IS NOT NULL;

CREATE FUNCTION hr.validate_payroll_validation_retry()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  source_period uuid;
  source_status text;
BEGIN
  IF NEW.retry_of_run_id IS NULL THEN RETURN NEW; END IF;
  SELECT period_id,status INTO source_period,source_status
  FROM hr.payroll_run
  WHERE company_id=NEW.company_id AND id=NEW.retry_of_run_id
  FOR UPDATE;
  IF source_period IS DISTINCT FROM NEW.period_id
     OR source_status IS DISTINCT FROM 'validation'
     OR NEW.status IS DISTINCT FROM 'draft'
     OR NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'validation retry must be a new draft for a validation run'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER payroll_run_validation_retry_validate
  BEFORE INSERT ON hr.payroll_run
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_validation_retry();
