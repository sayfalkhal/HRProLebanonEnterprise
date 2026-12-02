ALTER TABLE hr.payroll_run
  ADD COLUMN corrects_run_id uuid;

ALTER TABLE hr.payroll_run
  ADD CONSTRAINT payroll_run_corrects_run_fk
  FOREIGN KEY(company_id,corrects_run_id)
  REFERENCES hr.payroll_run(company_id,id);

CREATE UNIQUE INDEX payroll_run_one_correction_idx
  ON hr.payroll_run(company_id,corrects_run_id)
  WHERE corrects_run_id IS NOT NULL;

CREATE TABLE hr.payroll_run_correction (
  company_id uuid NOT NULL,
  id uuid NOT NULL,
  run_id uuid NOT NULL,
  reason_ciphertext bytea NOT NULL CHECK (octet_length(reason_ciphertext)>=32),
  requested_by uuid NOT NULL REFERENCES hr.app_user(id),
  request_operation uuid NOT NULL,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','approved','rejected')),
  decided_by uuid REFERENCES hr.app_user(id),
  decision_operation uuid,
  decided_at timestamptz,
  corrective_run_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,run_id,request_operation),
  UNIQUE(company_id,corrective_run_id),
  FOREIGN KEY(company_id,run_id) REFERENCES hr.payroll_run(company_id,id),
  FOREIGN KEY(company_id,corrective_run_id)
    REFERENCES hr.payroll_run(company_id,id),
  CHECK (
    (status='pending' AND decided_by IS NULL AND decision_operation IS NULL
      AND decided_at IS NULL AND corrective_run_id IS NULL)
    OR (status='approved' AND decided_by IS NOT NULL
      AND decision_operation IS NOT NULL AND decided_at IS NOT NULL
      AND corrective_run_id IS NOT NULL)
    OR (status='rejected' AND decided_by IS NOT NULL
      AND decision_operation IS NOT NULL AND decided_at IS NOT NULL
      AND corrective_run_id IS NULL)
  )
);

CREATE UNIQUE INDEX payroll_run_correction_open_idx
  ON hr.payroll_run_correction(company_id,run_id)
  WHERE status IN ('pending','approved');

CREATE INDEX payroll_run_correction_history_idx
  ON hr.payroll_run_correction(company_id,run_id,created_at DESC);

ALTER TABLE hr.payroll_run_correction ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_run_correction_read ON hr.payroll_run_correction
  FOR SELECT USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_correction_insert ON hr.payroll_run_correction
  FOR INSERT WITH CHECK (requested_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_correction_update ON hr.payroll_run_correction
  FOR UPDATE USING (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'))
  WITH CHECK (hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE FUNCTION hr.validate_payroll_run_correction()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  source_status text;
  actual_actor uuid;
  actual_operation uuid;
  child_source uuid;
  child_status text;
  child_creator uuid;
BEGIN
  actual_actor := hr.actor_id();
  actual_operation := nullif(current_setting('hr.operation_id',true),'')::uuid;
  IF TG_OP='INSERT' THEN
    IF NEW.requested_by IS DISTINCT FROM actual_actor
       OR NEW.request_operation IS DISTINCT FROM actual_operation
       OR NEW.status IS DISTINCT FROM 'pending' THEN
      RAISE EXCEPTION 'correction request requires the authenticated operation'
        USING ERRCODE='P0409';
    END IF;
    SELECT status INTO source_status FROM hr.payroll_run
    WHERE company_id=NEW.company_id AND id=NEW.run_id FOR UPDATE;
    IF source_status IS DISTINCT FROM 'locked' THEN
      RAISE EXCEPTION 'only a locked payroll run can be corrected'
        USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.company_id IS DISTINCT FROM OLD.company_id
     OR NEW.id IS DISTINCT FROM OLD.id
     OR NEW.run_id IS DISTINCT FROM OLD.run_id
     OR NEW.reason_ciphertext IS DISTINCT FROM OLD.reason_ciphertext
     OR NEW.requested_by IS DISTINCT FROM OLD.requested_by
     OR NEW.request_operation IS DISTINCT FROM OLD.request_operation
     OR OLD.status IS DISTINCT FROM 'pending'
     OR NEW.status NOT IN ('approved','rejected')
     OR NEW.decided_by IS DISTINCT FROM actual_actor
     OR NEW.decision_operation IS DISTINCT FROM actual_operation
     OR NEW.decided_at IS NULL
     OR NEW.decided_at < OLD.created_at
     OR NEW.decided_by=OLD.requested_by THEN
    RAISE EXCEPTION 'correction decision requires an independent authorized operation'
      USING ERRCODE='P0409';
  END IF;

  SELECT status INTO source_status FROM hr.payroll_run
  WHERE company_id=NEW.company_id AND id=NEW.run_id FOR UPDATE;
  IF source_status IS DISTINCT FROM 'locked' THEN
    RAISE EXCEPTION 'the source payroll run is no longer locked'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.status='approved' THEN
    SELECT corrects_run_id,status,created_by INTO child_source,child_status,child_creator
    FROM hr.payroll_run
    WHERE company_id=NEW.company_id AND id=NEW.corrective_run_id;
    IF child_source IS DISTINCT FROM NEW.run_id
       OR child_status IS DISTINCT FROM 'draft'
       OR child_creator IS DISTINCT FROM actual_actor THEN
      RAISE EXCEPTION 'approved correction must create a linked draft run'
        USING ERRCODE='P0409';
    END IF;
  ELSIF NEW.corrective_run_id IS NOT NULL THEN
    RAISE EXCEPTION 'rejected corrections cannot create a payroll run'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER payroll_run_correction_validate
  BEFORE INSERT OR UPDATE ON hr.payroll_run_correction
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_run_correction();
