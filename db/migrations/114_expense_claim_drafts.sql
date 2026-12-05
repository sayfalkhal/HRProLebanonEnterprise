CREATE TABLE hr.expense_claim (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL,
  branch_id_at_submission uuid,
  status text NOT NULL CHECK (status IN (
    'draft','submitted','approved','rejected','withdrawn'
  )),
  version integer NOT NULL CHECK (version > 0),
  current_revision integer NOT NULL CHECK (current_revision > 0),
  submitted_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_operation uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,branch_id_at_submission) REFERENCES hr.branch(company_id,id)
);
CREATE INDEX expense_claim_employee_timeline_idx
  ON hr.expense_claim(company_id,employee_id,created_at DESC,id);
CREATE INDEX expense_claim_branch_queue_idx
  ON hr.expense_claim(company_id,branch_id_at_submission,status,created_at,id);

CREATE TABLE hr.expense_claim_revision (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  claim_id uuid NOT NULL,
  revision integer NOT NULL CHECK (revision > 0),
  incurred_on date NOT NULL,
  amount numeric NOT NULL CHECK (amount > 0),
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  category_id uuid,
  project_reference text CHECK (
    project_reference IS NULL OR length(btrim(project_reference)) BETWEEN 1 AND 200
  ),
  cost_center_id uuid,
  purpose_ciphertext bytea NOT NULL CHECK (
    octet_length(purpose_ciphertext) BETWEEN 30 AND 32768
  ),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,claim_id,revision),
  UNIQUE(company_id,employee_id,claim_id,revision),
  FOREIGN KEY(company_id,employee_id,claim_id)
    REFERENCES hr.expense_claim(company_id,employee_id,id),
  FOREIGN KEY(company_id,cost_center_id)
    REFERENCES hr.organization_unit(company_id,id)
);

CREATE TABLE hr.expense_claim_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  claim_id uuid NOT NULL,
  version integer NOT NULL CHECK (version > 0),
  event text NOT NULL CHECK (event IN (
    'draft_created','draft_revised','withdrawn','submitted','approved',
    'rejected','corrected'
  )),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,claim_id,version),
  FOREIGN KEY(company_id,employee_id,claim_id)
    REFERENCES hr.expense_claim(company_id,employee_id,id)
);
CREATE INDEX expense_claim_event_timeline_idx
  ON hr.expense_claim_event(company_id,claim_id,version DESC);

CREATE FUNCTION hr.expense_claim_employee_access(
  p_company uuid,p_employee uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT hr.employee_has_access(p_company,p_employee,p_permission)
    AND hr.attendance_employee_has_access(
      p_company,p_employee,'employee.read_sensitive')
$$;
REVOKE ALL ON FUNCTION hr.expense_claim_employee_access(uuid,uuid,text)
  FROM PUBLIC;

CREATE FUNCTION hr.expense_claim_employee_snapshot(
  p_company uuid,p_employee uuid,p_permission text
) RETURNS TABLE(branch_id uuid,employee_version integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF p_permission NOT IN ('expense.claim.submit','expense.claim.read') THEN
    RAISE EXCEPTION 'expense claim employee scope denied' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
    SELECT e.branch_id,e.version
    FROM hr.employee e
    WHERE e.company_id=p_company AND e.id=p_employee AND e.archived_at IS NULL
      AND hr.expense_claim_employee_access(p_company,p_employee,p_permission);
END
$$;
REVOKE ALL ON FUNCTION hr.expense_claim_employee_snapshot(uuid,uuid,text)
  FROM PUBLIC;

ALTER TABLE hr.expense_claim ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.expense_claim_revision ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.expense_claim_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY expense_claim_read ON hr.expense_claim FOR SELECT USING (
  hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.read')
);
CREATE POLICY expense_claim_creator_read ON hr.expense_claim FOR SELECT USING (
  submitted_by=hr.actor_id()
  AND hr.expense_claim_employee_access(
    company_id,employee_id,'expense.claim.submit')
);
CREATE POLICY expense_claim_draft_insert ON hr.expense_claim FOR INSERT WITH CHECK (
  status='draft' AND version=1 AND current_revision=1
  AND submitted_by=hr.actor_id()
  AND hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.submit')
);
CREATE POLICY expense_claim_draft_update ON hr.expense_claim FOR UPDATE
  USING (hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.submit'))
  WITH CHECK (hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.submit'));
CREATE POLICY expense_claim_revision_read ON hr.expense_claim_revision FOR SELECT USING (
  hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.read')
  OR (hr.expense_claim_employee_access(
      company_id,employee_id,'expense.claim.submit')
    AND EXISTS (
      SELECT 1 FROM hr.expense_claim c
      WHERE c.company_id=expense_claim_revision.company_id
        AND c.employee_id=expense_claim_revision.employee_id
        AND c.id=expense_claim_revision.claim_id
        AND c.submitted_by=hr.actor_id()
    ))
);
CREATE POLICY expense_claim_revision_insert ON hr.expense_claim_revision FOR INSERT
  WITH CHECK (
    created_by=hr.actor_id()
    AND hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.submit')
  );
CREATE POLICY expense_claim_event_read ON hr.expense_claim_event FOR SELECT USING (
  hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.read')
  OR (hr.expense_claim_employee_access(
      company_id,employee_id,'expense.claim.submit')
    AND EXISTS (
      SELECT 1 FROM hr.expense_claim c
      WHERE c.company_id=expense_claim_event.company_id
        AND c.employee_id=expense_claim_event.employee_id
        AND c.id=expense_claim_event.claim_id
        AND c.submitted_by=hr.actor_id()
    ))
);
CREATE POLICY expense_claim_event_insert ON hr.expense_claim_event FOR INSERT
  WITH CHECK (
    actor_id=hr.actor_id()
    AND hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.submit')
  );

CREATE FUNCTION hr.guard_expense_claim_draft()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  current_operation uuid;
  employee_branch uuid;
  employee_archived timestamptz;
  revision_creator uuid;
BEGIN
  current_operation := NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF current_operation IS NULL
      OR (TG_OP='INSERT' AND (NEW.submitted_by IS DISTINCT FROM hr.actor_id()
        OR NEW.created_operation IS DISTINCT FROM current_operation))
      OR (TG_OP='UPDATE' AND NEW.submitted_by IS DISTINCT FROM OLD.submitted_by) THEN
    RAISE EXCEPTION 'expense claim actor or operation mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT branch_id,archived_at INTO employee_branch,employee_archived
  FROM hr.employee
  WHERE company_id=NEW.company_id AND id=NEW.employee_id FOR UPDATE;
  IF NOT FOUND OR employee_archived IS NOT NULL
      OR NEW.branch_id_at_submission IS DISTINCT FROM employee_branch THEN
    RAISE EXCEPTION 'expense claim employee unavailable' USING ERRCODE='P0409';
  END IF;
  IF NOT hr.expense_claim_employee_access(
      NEW.company_id,NEW.employee_id,'expense.claim.submit') THEN
    RAISE EXCEPTION 'expense claim access denied' USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.status<>'draft' OR NEW.version<>1 OR NEW.current_revision<>1 THEN
      RAISE EXCEPTION 'expense claim must start as a draft' USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.id IS DISTINCT FROM OLD.id
        OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
        OR NEW.branch_id_at_submission IS DISTINCT FROM OLD.branch_id_at_submission
        OR NEW.submitted_by IS DISTINCT FROM OLD.submitted_by
        OR NEW.created_operation IS DISTINCT FROM OLD.created_operation
        OR OLD.status<>'draft' OR NEW.version<>OLD.version+1 THEN
      RAISE EXCEPTION 'expense claim version conflict' USING ERRCODE='P0409';
    END IF;
    IF NEW.status=OLD.status THEN
      IF NEW.current_revision<>OLD.current_revision+1 THEN
        RAISE EXCEPTION 'expense claim revision conflict' USING ERRCODE='P0409';
      END IF;
      SELECT created_by INTO revision_creator
      FROM hr.expense_claim_revision
      WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
        AND claim_id=NEW.id AND revision=NEW.current_revision;
      IF NOT FOUND OR revision_creator IS DISTINCT FROM hr.actor_id() THEN
        RAISE EXCEPTION 'expense claim revision is missing' USING ERRCODE='P0409';
      END IF;
    ELSIF NEW.status='withdrawn' THEN
      IF NEW.current_revision<>OLD.current_revision THEN
        RAISE EXCEPTION 'expense claim withdrawal revision mismatch' USING ERRCODE='P0409';
      END IF;
    ELSE
      RAISE EXCEPTION 'expense claim transition is unavailable in draft workflow'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_draft() FROM PUBLIC;
CREATE TRIGGER expense_claim_draft_guard
  BEFORE INSERT OR UPDATE ON hr.expense_claim
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_draft();

CREATE FUNCTION hr.guard_expense_claim_revision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  claim_status text;
  current_revision integer;
  current_operation uuid;
BEGIN
  current_operation := NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM current_operation THEN
    RAISE EXCEPTION 'expense revision actor or operation mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT status,current_revision INTO claim_status,current_revision
  FROM hr.expense_claim
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
    AND id=NEW.claim_id FOR UPDATE;
  IF NOT FOUND OR claim_status<>'draft'
      OR NEW.revision NOT BETWEEN current_revision AND current_revision+1 THEN
    RAISE EXCEPTION 'expense claim revision conflict' USING ERRCODE='P0409';
  END IF;
  IF NEW.cost_center_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.organization_unit u
    WHERE u.company_id=NEW.company_id AND u.id=NEW.cost_center_id
      AND u.kind='cost_center' AND u.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'expense claim cost center unavailable' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_revision() FROM PUBLIC;
CREATE TRIGGER expense_claim_revision_guard
  BEFORE INSERT ON hr.expense_claim_revision
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_revision();

CREATE FUNCTION hr.guard_expense_claim_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  claim_status text;
  claim_version integer;
  claim_revision integer;
  submitter uuid;
  current_operation uuid;
BEGIN
  current_operation := NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM current_operation THEN
    RAISE EXCEPTION 'expense claim event actor or operation mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT status,version,current_revision,submitted_by
    INTO claim_status,claim_version,claim_revision,submitter
  FROM hr.expense_claim
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
    AND id=NEW.claim_id;
  IF NOT FOUND OR NEW.version<>claim_version
      OR (NEW.event='draft_created' AND
        (claim_version<>1 OR claim_status<>'draft' OR submitter<>NEW.actor_id))
      OR (NEW.event='draft_revised' AND
        (claim_status<>'draft' OR claim_revision<>claim_version))
      OR (NEW.event='withdrawn' AND claim_status<>'withdrawn')
      OR NEW.event NOT IN ('draft_created','draft_revised','withdrawn') THEN
    RAISE EXCEPTION 'expense claim event conflicts with current state' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_event() FROM PUBLIC;
CREATE TRIGGER expense_claim_event_guard
  BEFORE INSERT ON hr.expense_claim_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_event();

CREATE FUNCTION hr.reject_expense_claim_history_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'expense claim history is append only' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.reject_expense_claim_history_mutation() FROM PUBLIC;
CREATE TRIGGER expense_claim_revision_immutable
  BEFORE UPDATE OR DELETE ON hr.expense_claim_revision
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();
CREATE TRIGGER expense_claim_event_immutable
  BEFORE UPDATE OR DELETE ON hr.expense_claim_event
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();
CREATE TRIGGER expense_claim_delete_guard
  BEFORE DELETE ON hr.expense_claim
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();

CREATE FUNCTION hr.guard_expense_claim_state_checkpoint()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM hr.expense_claim_revision r
    WHERE r.company_id=NEW.company_id AND r.employee_id=NEW.employee_id
      AND r.claim_id=NEW.id AND r.revision=NEW.current_revision
  ) OR NOT EXISTS (
    SELECT 1 FROM hr.expense_claim_event e
    WHERE e.company_id=NEW.company_id AND e.employee_id=NEW.employee_id
      AND e.claim_id=NEW.id AND e.version=NEW.version
  ) THEN
    RAISE EXCEPTION 'expense claim checkpoint missing' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_state_checkpoint() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER expense_claim_state_checkpoint
  AFTER INSERT OR UPDATE ON hr.expense_claim
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_state_checkpoint();

REVOKE UPDATE,DELETE ON hr.expense_claim,hr.expense_claim_revision,
  hr.expense_claim_event FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.expense_claim,hr.expense_claim_revision,hr.expense_claim_event FROM hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim TO hrpro_api';
    EXECUTE 'GRANT UPDATE(status,version,current_revision,updated_at) ON hr.expense_claim TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim_revision,hr.expense_claim_event TO hrpro_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.expense_claim_event_id_seq TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_employee_access(uuid,uuid,text) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_employee_snapshot(uuid,uuid,text) TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.expense_claim_revision,hr.expense_claim_event FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.expense_claim,hr.expense_claim_revision,hr.expense_claim_event FROM hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(status,version,current_revision,updated_at) ON hr.expense_claim TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim_revision,hr.expense_claim_event TO hr_dev_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.expense_claim_event_id_seq TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_employee_access(uuid,uuid,text) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_employee_snapshot(uuid,uuid,text) TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.expense_claim_revision,hr.expense_claim_event FROM hr_dev_api';
  END IF;
END
$$;
