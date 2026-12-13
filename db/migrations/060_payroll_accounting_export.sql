CREATE TABLE hr.payroll_accounting_export (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  run_id uuid NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  file_name text NOT NULL CHECK (file_name ~ '^[a-zA-Z0-9._-]{1,120}\.csv$'),
  sha256 char(64) NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  row_count integer NOT NULL CHECK (row_count > 0),
  content_ciphertext bytea NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,run_id),
  UNIQUE(company_id,operation_id),
  FOREIGN KEY(company_id,run_id) REFERENCES hr.payroll_run(company_id,id)
);

ALTER TABLE hr.payroll_accounting_export ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_accounting_export_read ON hr.payroll_accounting_export
  FOR SELECT USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_accounting_export_insert ON hr.payroll_accounting_export
  FOR INSERT WITH CHECK (created_by=hr.actor_id()
    AND operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE FUNCTION hr.validate_payroll_accounting_export()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  run_status text;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
     OR NEW.operation_id IS DISTINCT FROM
       nullif(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'accounting export requires the authenticated operation'
      USING ERRCODE='P0409';
  END IF;
  SELECT status INTO run_status FROM hr.payroll_run
  WHERE company_id=NEW.company_id AND id=NEW.run_id FOR UPDATE;
  IF run_status IS DISTINCT FROM 'paid' THEN
    RAISE EXCEPTION 'only fully paid payroll can be exported'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER payroll_accounting_export_validate
  BEFORE INSERT ON hr.payroll_accounting_export
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_accounting_export();

REVOKE UPDATE, DELETE ON hr.payroll_accounting_export FROM PUBLIC;
