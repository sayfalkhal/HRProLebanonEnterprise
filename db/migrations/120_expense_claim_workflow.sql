ALTER TABLE hr.expense_claim
  ADD COLUMN current_cycle integer NOT NULL DEFAULT 0 CHECK (current_cycle>=0);

ALTER TABLE hr.expense_claim_event
  DROP CONSTRAINT expense_claim_event_event_check;
ALTER TABLE hr.expense_claim_event
  ADD CONSTRAINT expense_claim_event_event_check CHECK (event IN (
    'draft_created','draft_revised','withdrawn','submitted','approved',
    'rejected','corrected','review_approved','resubmitted'
  ));

CREATE TABLE hr.expense_claim_category (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  branch_id uuid,
  code text NOT NULL CHECK (code=btrim(code) AND length(code) BETWEEN 1 AND 80),
  label_ar text NOT NULL CHECK (length(btrim(label_ar)) BETWEEN 1 AND 200),
  label_en text NOT NULL CHECK (length(btrim(label_en)) BETWEEN 1 AND 200),
  label_fr text NOT NULL CHECK (length(btrim(label_fr)) BETWEEN 1 AND 200),
  active boolean NOT NULL,
  version integer NOT NULL CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id)
);
CREATE UNIQUE INDEX expense_claim_category_company_code_idx
  ON hr.expense_claim_category(company_id,lower(code)) WHERE branch_id IS NULL;
CREATE UNIQUE INDEX expense_claim_category_branch_code_idx
  ON hr.expense_claim_category(company_id,branch_id,lower(code)) WHERE branch_id IS NOT NULL;

CREATE TABLE hr.expense_claim_currency (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  branch_id uuid,
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  active boolean NOT NULL,
  version integer NOT NULL CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  UNIQUE(company_id,branch_id,currency)
);
CREATE UNIQUE INDEX expense_claim_currency_company_scope_idx
  ON hr.expense_claim_currency(company_id,currency) WHERE branch_id IS NULL;

CREATE TABLE hr.expense_claim_review_policy (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  branch_id uuid,
  reviewer_user_ids uuid[] NOT NULL CHECK (cardinality(reviewer_user_ids)>0),
  active boolean NOT NULL,
  version integer NOT NULL CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id)
);
CREATE UNIQUE INDEX expense_claim_one_active_company_review_policy_idx
  ON hr.expense_claim_review_policy(company_id)
  WHERE active AND branch_id IS NULL;
CREATE UNIQUE INDEX expense_claim_one_active_branch_review_policy_idx
  ON hr.expense_claim_review_policy(company_id,branch_id)
  WHERE active AND branch_id IS NOT NULL;

CREATE TABLE hr.expense_claim_config_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  branch_id uuid,
  resource_type text NOT NULL CHECK (resource_type IN ('category','currency','review_policy')),
  resource_id uuid NOT NULL,
  version integer NOT NULL CHECK (version>0),
  event text NOT NULL CHECK (event IN ('created','updated')),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  snapshot jsonb NOT NULL CHECK (jsonb_typeof(snapshot)='object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  UNIQUE(company_id,resource_type,resource_id,version)
);

CREATE TABLE hr.expense_claim_review_cycle (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  claim_id uuid NOT NULL,
  revision integer NOT NULL,
  cycle integer NOT NULL CHECK (cycle>0),
  branch_id uuid,
  policy_id uuid NOT NULL,
  policy_version integer NOT NULL CHECK (policy_version>0),
  reviewer_user_ids uuid[] NOT NULL CHECK (cardinality(reviewer_user_ids)>0),
  submitted_by uuid NOT NULL REFERENCES hr.app_user(id),
  status text NOT NULL CHECK (status IN ('pending','approved','rejected')),
  operation_id uuid NOT NULL,
  submitted_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,claim_id,cycle),
  UNIQUE(company_id,employee_id,claim_id,revision,cycle),
  UNIQUE(company_id,employee_id,claim_id,cycle),
  FOREIGN KEY(company_id,employee_id,claim_id)
    REFERENCES hr.expense_claim(company_id,employee_id,id),
  FOREIGN KEY(company_id,claim_id,revision)
    REFERENCES hr.expense_claim_revision(company_id,claim_id,revision),
  FOREIGN KEY(company_id,policy_id)
    REFERENCES hr.expense_claim_review_policy(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id)
);
CREATE INDEX expense_claim_review_cycle_pending_idx
  ON hr.expense_claim_review_cycle(company_id,branch_id,status,submitted_at);

CREATE TABLE hr.expense_claim_review_step (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  claim_id uuid NOT NULL,
  cycle integer NOT NULL,
  step_number integer NOT NULL CHECK (step_number>0),
  reviewer_user_id uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,claim_id,cycle,step_number),
  UNIQUE(company_id,claim_id,cycle,reviewer_user_id),
  UNIQUE(company_id,employee_id,claim_id,cycle,step_number),
  FOREIGN KEY(company_id,employee_id,claim_id,cycle)
    REFERENCES hr.expense_claim_review_cycle(company_id,employee_id,claim_id,cycle)
);

CREATE TABLE hr.expense_claim_review_decision (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  claim_id uuid NOT NULL,
  cycle integer NOT NULL,
  step_number integer NOT NULL,
  decision text NOT NULL CHECK (decision IN ('approve','reject')),
  reason text,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  decided_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,claim_id,cycle,step_number),
  FOREIGN KEY(company_id,employee_id,claim_id,cycle,step_number)
    REFERENCES hr.expense_claim_review_step(company_id,employee_id,claim_id,cycle,step_number),
  CHECK ((decision='reject' AND length(btrim(COALESCE(reason,''))) BETWEEN 1 AND 2000)
      OR (decision='approve' AND reason IS NULL))
);

CREATE OR REPLACE FUNCTION hr.expense_claim_employee_access(
  p_company uuid,p_employee uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT hr.employee_has_access(p_company,p_employee,p_permission)
    AND hr.employee_has_access(p_company,p_employee,'employee.read_sensitive')
$$;

CREATE OR REPLACE FUNCTION hr.expense_claim_employee_snapshot(
  p_company uuid,p_employee uuid,p_permission text
) RETURNS TABLE(branch_id uuid,employee_version integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF p_permission NOT IN ('expense.claim.submit','expense.claim.read','expense.claim.review') THEN
    RAISE EXCEPTION 'expense claim employee scope denied' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT e.branch_id,e.version FROM hr.employee e
    WHERE e.company_id=p_company AND e.id=p_employee AND e.archived_at IS NULL
      AND hr.expense_claim_employee_access(p_company,p_employee,p_permission);
END
$$;

CREATE FUNCTION hr.expense_claim_user_has_permission(
  p_user uuid,p_company uuid,p_branch uuid,p_permission text
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT p_permission='expense.claim.review'
    AND EXISTS (SELECT 1 FROM hr.app_user u JOIN hr.membership m
      ON m.user_id=u.id AND m.company_id=p_company
      WHERE u.id=p_user AND u.disabled_at IS NULL)
    AND (EXISTS (SELECT 1 FROM hr.permission_grant g
        WHERE g.company_id=p_company AND g.user_id=p_user
          AND g.permission=p_permission)
      OR EXISTS (SELECT 1 FROM hr.user_company_role u
        JOIN hr.role_permission rp USING(company_id,role_code)
        WHERE u.company_id=p_company AND u.user_id=p_user
          AND rp.permission=p_permission)
      OR (p_branch IS NOT NULL AND EXISTS (
        SELECT 1 FROM hr.user_branch_role u
        JOIN hr.role_permission rp USING(company_id,role_code)
        WHERE u.company_id=p_company AND u.branch_id=p_branch
          AND u.user_id=p_user AND rp.permission=p_permission)))
$$;
REVOKE ALL ON FUNCTION hr.expense_claim_user_has_permission(uuid,uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.expense_claim_workflow_employee_access(
  p_company uuid,p_employee uuid,p_permission text
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_permission IN ('expense.claim.submit','expense.claim.review','expense.claim.read')
    AND hr.employee_has_access(p_company,p_employee,p_permission)
    AND hr.employee_has_access(p_company,p_employee,'employee.read_sensitive')
$$;
REVOKE ALL ON FUNCTION hr.expense_claim_workflow_employee_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.expense_claim_actor_on_cycle(p_company uuid,p_claim uuid,p_cycle integer)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
    WHERE s.company_id=p_company AND s.claim_id=p_claim AND s.cycle=p_cycle
      AND s.reviewer_user_id=hr.actor_id())
$$;
REVOKE ALL ON FUNCTION hr.expense_claim_actor_on_cycle(uuid,uuid,integer) FROM PUBLIC;

CREATE FUNCTION hr.expense_claim_config_access(
  p_company uuid,p_branch uuid
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT CASE WHEN p_branch IS NULL THEN hr.can_access(p_company,'expense.claim.configure')
    ELSE hr.can_access(p_company,'expense.claim.configure')
      OR hr.can_access_branch(p_company,p_branch,'expense.claim.configure') END
$$;
REVOKE ALL ON FUNCTION hr.expense_claim_config_access(uuid,uuid) FROM PUBLIC;

ALTER TABLE hr.expense_claim_category ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.expense_claim_currency ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.expense_claim_review_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.expense_claim_config_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.expense_claim_review_cycle ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.expense_claim_review_step ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.expense_claim_review_decision ENABLE ROW LEVEL SECURITY;

CREATE POLICY expense_claim_category_read ON hr.expense_claim_category FOR SELECT
  USING (hr.expense_claim_config_access(company_id,branch_id)
    OR (active AND ((branch_id IS NULL
      AND hr.can_access(company_id,'expense.claim.submit')
      AND hr.can_access(company_id,'employee.read_sensitive'))
      OR (branch_id IS NOT NULL
        AND hr.can_access_branch(company_id,branch_id,'expense.claim.submit')
        AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')))));
CREATE POLICY expense_claim_category_insert ON hr.expense_claim_category FOR INSERT
  WITH CHECK (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_category_update ON hr.expense_claim_category FOR UPDATE
  USING (hr.expense_claim_config_access(company_id,branch_id))
  WITH CHECK (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_currency_read ON hr.expense_claim_currency FOR SELECT
  USING (hr.expense_claim_config_access(company_id,branch_id)
    OR (active AND ((branch_id IS NULL
      AND hr.can_access(company_id,'expense.claim.submit')
      AND hr.can_access(company_id,'employee.read_sensitive'))
      OR (branch_id IS NOT NULL
        AND hr.can_access_branch(company_id,branch_id,'expense.claim.submit')
        AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')))));
CREATE POLICY expense_claim_currency_insert ON hr.expense_claim_currency FOR INSERT
  WITH CHECK (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_currency_update ON hr.expense_claim_currency FOR UPDATE
  USING (hr.expense_claim_config_access(company_id,branch_id))
  WITH CHECK (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_policy_read ON hr.expense_claim_review_policy FOR SELECT
  USING (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_policy_insert ON hr.expense_claim_review_policy FOR INSERT
  WITH CHECK (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_policy_update ON hr.expense_claim_review_policy FOR UPDATE
  USING (hr.expense_claim_config_access(company_id,branch_id))
  WITH CHECK (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_config_event_read ON hr.expense_claim_config_event FOR SELECT
  USING (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_config_event_insert ON hr.expense_claim_config_event FOR INSERT
  WITH CHECK (actor_id=hr.actor_id()
    AND hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_review_cycle_read ON hr.expense_claim_review_cycle FOR SELECT
  USING (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.read')
    OR (submitted_by=hr.actor_id() AND hr.expense_claim_workflow_employee_access(
      company_id,employee_id,'expense.claim.submit')));
CREATE POLICY expense_claim_review_cycle_reviewer_read ON hr.expense_claim_review_cycle FOR SELECT
  USING (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review')
    AND hr.expense_claim_actor_on_cycle(company_id,claim_id,cycle));
CREATE POLICY expense_claim_review_cycle_insert ON hr.expense_claim_review_cycle FOR INSERT
  WITH CHECK (submitted_by=hr.actor_id()
    AND hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.submit'));
CREATE POLICY expense_claim_review_cycle_update ON hr.expense_claim_review_cycle FOR UPDATE
  USING (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review')
    AND EXISTS (SELECT 1 FROM hr.expense_claim_review_decision d
      WHERE d.company_id=expense_claim_review_cycle.company_id
        AND d.claim_id=expense_claim_review_cycle.claim_id
        AND d.cycle=expense_claim_review_cycle.cycle
        AND d.actor_id=hr.actor_id()
        AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid))
  WITH CHECK (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review'));
CREATE POLICY expense_claim_review_step_read ON hr.expense_claim_review_step FOR SELECT
  USING (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.read')
    OR EXISTS (SELECT 1 FROM hr.expense_claim_review_cycle c
      WHERE c.company_id=expense_claim_review_step.company_id
        AND c.claim_id=expense_claim_review_step.claim_id
        AND c.cycle=expense_claim_review_step.cycle
        AND c.submitted_by=hr.actor_id()
        AND hr.expense_claim_workflow_employee_access(c.company_id,c.employee_id,'expense.claim.submit'))
    OR (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review')
      AND hr.expense_claim_actor_on_cycle(company_id,claim_id,cycle)));
CREATE POLICY expense_claim_review_step_insert ON hr.expense_claim_review_step FOR INSERT
  WITH CHECK (EXISTS (SELECT 1 FROM hr.expense_claim_review_cycle c
    WHERE c.company_id=expense_claim_review_step.company_id
      AND c.claim_id=expense_claim_review_step.claim_id
      AND c.cycle=expense_claim_review_step.cycle
      AND c.submitted_by=hr.actor_id()));
CREATE POLICY expense_claim_review_decision_read ON hr.expense_claim_review_decision FOR SELECT
  USING (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.read')
    OR actor_id=hr.actor_id()
    OR (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review')
      AND hr.expense_claim_actor_on_cycle(company_id,claim_id,cycle)));
CREATE POLICY expense_claim_review_decision_insert ON hr.expense_claim_review_decision FOR INSERT
  WITH CHECK (actor_id=hr.actor_id()
    AND hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review'));

CREATE POLICY expense_claim_reviewer_read ON hr.expense_claim FOR SELECT USING (
  hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review')
  AND EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
    WHERE s.company_id=expense_claim.company_id AND s.claim_id=expense_claim.id
      AND s.reviewer_user_id=hr.actor_id()));
CREATE POLICY expense_claim_reviewer_update ON hr.expense_claim FOR UPDATE
  USING (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review')
    AND EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
      WHERE s.company_id=expense_claim.company_id AND s.claim_id=expense_claim.id
        AND s.cycle=expense_claim.current_cycle AND s.reviewer_user_id=hr.actor_id()))
  WITH CHECK (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review'));
CREATE POLICY expense_claim_reviewer_revision_read ON hr.expense_claim_revision FOR SELECT
  USING (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review')
    AND EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
      WHERE s.company_id=expense_claim_revision.company_id AND s.claim_id=expense_claim_revision.claim_id
        AND s.revision=expense_claim_revision.revision AND s.reviewer_user_id=hr.actor_id()));
CREATE POLICY expense_claim_reviewer_event_read ON hr.expense_claim_event FOR SELECT
  USING (hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review')
    AND EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
      WHERE s.company_id=expense_claim_event.company_id AND s.claim_id=expense_claim_event.claim_id
        AND s.reviewer_user_id=hr.actor_id()));
CREATE POLICY expense_claim_review_event_insert ON hr.expense_claim_event FOR INSERT
  WITH CHECK (actor_id=hr.actor_id()
    AND hr.expense_claim_workflow_employee_access(company_id,employee_id,'expense.claim.review'));

CREATE FUNCTION hr.guard_expense_claim_category()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.version<>1 OR NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NEW.updated_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'expense category creation actor/version mismatch' USING ERRCODE='P0409';
    END IF;
  ELSIF NEW.company_id IS DISTINCT FROM OLD.company_id OR NEW.id IS DISTINCT FROM OLD.id
      OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
      OR NEW.created_by IS DISTINCT FROM OLD.created_by OR NEW.created_at IS DISTINCT FROM OLD.created_at
      OR NEW.version<>OLD.version+1 OR NEW.updated_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'expense category update conflict' USING ERRCODE='P0409';
  END IF;
  IF NOT hr.expense_claim_config_access(NEW.company_id,NEW.branch_id) THEN
    RAISE EXCEPTION 'expense category scope denied' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_category() FROM PUBLIC;
CREATE TRIGGER expense_claim_category_guard BEFORE INSERT OR UPDATE ON hr.expense_claim_category
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_category();

CREATE FUNCTION hr.guard_expense_claim_currency()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.version<>1 OR NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NEW.updated_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'expense currency creation actor/version mismatch' USING ERRCODE='P0409';
    END IF;
  ELSIF NEW.company_id IS DISTINCT FROM OLD.company_id OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
      OR NEW.currency IS DISTINCT FROM OLD.currency OR NEW.created_by IS DISTINCT FROM OLD.created_by
      OR NEW.created_at IS DISTINCT FROM OLD.created_at OR NEW.version<>OLD.version+1
      OR NEW.updated_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'expense currency update conflict' USING ERRCODE='P0409';
  END IF;
  IF NOT hr.expense_claim_config_access(NEW.company_id,NEW.branch_id) THEN
    RAISE EXCEPTION 'expense currency scope denied' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_currency() FROM PUBLIC;
CREATE TRIGGER expense_claim_currency_guard BEFORE INSERT OR UPDATE ON hr.expense_claim_currency
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_currency();

CREATE FUNCTION hr.guard_expense_claim_policy()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE reviewer uuid;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.version<>1 OR NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NEW.updated_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'expense review policy creation actor/version mismatch' USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.company_id IS DISTINCT FROM OLD.company_id OR NEW.id IS DISTINCT FROM OLD.id
        OR NEW.branch_id IS DISTINCT FROM OLD.branch_id OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.created_at IS DISTINCT FROM OLD.created_at OR NEW.version<>OLD.version+1
        OR NEW.updated_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'expense review policy update conflict' USING ERRCODE='P0409';
    END IF;
  END IF;
  IF (SELECT count(DISTINCT x) FROM unnest(NEW.reviewer_user_ids) x)
       <>cardinality(NEW.reviewer_user_ids) THEN
    RAISE EXCEPTION 'expense review policy reviewer list must be unique' USING ERRCODE='23514';
  END IF;
  FOREACH reviewer IN ARRAY NEW.reviewer_user_ids LOOP
    IF NOT hr.expense_claim_user_has_permission(
      reviewer,NEW.company_id,NEW.branch_id,'expense.claim.review') THEN
      RAISE EXCEPTION 'expense reviewer lacks exact-scope permission' USING ERRCODE='23514';
    END IF;
  END LOOP;
  IF NOT hr.expense_claim_config_access(NEW.company_id,NEW.branch_id) THEN
    RAISE EXCEPTION 'expense review policy scope denied' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_policy() FROM PUBLIC;
CREATE TRIGGER expense_claim_policy_guard BEFORE INSERT OR UPDATE ON hr.expense_claim_review_policy
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_policy();

CREATE FUNCTION hr.guard_expense_claim_workflow()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  employee_branch uuid;
  decision_row hr.expense_claim_review_decision%ROWTYPE;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.status<>'draft' OR NEW.version<>1 OR NEW.current_revision<>1
      OR NEW.current_cycle<>0 OR NEW.submitted_by IS DISTINCT FROM hr.actor_id()
      OR NEW.created_operation IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
      RAISE EXCEPTION 'expense claim creation actor/version mismatch' USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.company_id IS DISTINCT FROM OLD.company_id OR NEW.id IS DISTINCT FROM OLD.id
      OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
      OR NEW.branch_id_at_submission IS DISTINCT FROM OLD.branch_id_at_submission
      OR NEW.submitted_by IS DISTINCT FROM OLD.submitted_by
      OR NEW.created_operation IS DISTINCT FROM OLD.created_operation
      OR NEW.version<>OLD.version+1 THEN
    RAISE EXCEPTION 'expense claim identity/version conflict' USING ERRCODE='P0409';
  END IF;
  SELECT branch_id INTO employee_branch FROM hr.employee
    WHERE company_id=NEW.company_id AND id=NEW.employee_id AND archived_at IS NULL FOR UPDATE;
  IF NOT FOUND OR employee_branch IS DISTINCT FROM NEW.branch_id_at_submission THEN
    RAISE EXCEPTION 'expense claim employee branch changed' USING ERRCODE='P0409';
  END IF;
  IF NEW.status='draft' AND OLD.status='draft'
      AND NEW.current_revision=OLD.current_revision+1
      AND NEW.current_cycle=OLD.current_cycle
      AND EXISTS (SELECT 1 FROM hr.expense_claim_revision r
        WHERE r.company_id=NEW.company_id AND r.claim_id=NEW.id
          AND r.revision=NEW.current_revision AND r.created_by=hr.actor_id())
      AND hr.expense_claim_employee_access(NEW.company_id,NEW.employee_id,'expense.claim.submit') THEN
    RETURN NEW;
  END IF;
  IF NEW.status='withdrawn' AND OLD.status='draft'
      AND NEW.current_revision=OLD.current_revision AND NEW.current_cycle=OLD.current_cycle
      AND hr.expense_claim_employee_access(NEW.company_id,NEW.employee_id,'expense.claim.submit') THEN
    RETURN NEW;
  END IF;
  IF NEW.status='submitted' AND OLD.status IN ('draft','rejected')
      AND NEW.current_revision=OLD.current_revision AND NEW.current_cycle=OLD.current_cycle+1
      AND EXISTS (SELECT 1 FROM hr.expense_claim_review_cycle c
        WHERE c.company_id=NEW.company_id AND c.claim_id=NEW.id
          AND c.revision=NEW.current_revision AND c.cycle=NEW.current_cycle
          AND c.submitted_by=hr.actor_id()
          AND c.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid)
      AND hr.expense_claim_employee_access(NEW.company_id,NEW.employee_id,'expense.claim.submit') THEN
    RETURN NEW;
  END IF;
  IF OLD.status='submitted' AND NEW.status IN ('submitted','approved','rejected')
      AND NEW.current_revision=OLD.current_revision AND NEW.current_cycle=OLD.current_cycle
      AND EXISTS (SELECT 1 FROM hr.expense_claim_review_decision d
        WHERE d.company_id=NEW.company_id AND d.claim_id=NEW.id
          AND d.cycle=NEW.current_cycle AND d.actor_id=hr.actor_id()
          AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid)
      AND hr.expense_claim_employee_access(NEW.company_id,NEW.employee_id,'expense.claim.review') THEN
    SELECT * INTO decision_row FROM hr.expense_claim_review_decision d
      WHERE d.company_id=NEW.company_id AND d.claim_id=NEW.id
        AND d.cycle=NEW.current_cycle AND d.actor_id=hr.actor_id()
        AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
    IF decision_row.decision='reject' AND NEW.status='rejected' THEN
      RETURN NEW;
    END IF;
    IF decision_row.decision='approve' AND NEW.status='approved'
        AND NOT EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
          WHERE s.company_id=NEW.company_id AND s.claim_id=NEW.id
            AND s.cycle=NEW.current_cycle AND NOT EXISTS (
              SELECT 1 FROM hr.expense_claim_review_decision d
              WHERE d.company_id=s.company_id AND d.claim_id=s.claim_id
                AND d.cycle=s.cycle AND d.step_number=s.step_number
                AND d.decision='approve')) THEN
      RETURN NEW;
    END IF;
    IF decision_row.decision='approve' AND NEW.status='submitted'
        AND EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
          WHERE s.company_id=NEW.company_id AND s.claim_id=NEW.id
            AND s.cycle=NEW.current_cycle AND NOT EXISTS (
              SELECT 1 FROM hr.expense_claim_review_decision d
              WHERE d.company_id=s.company_id AND d.claim_id=s.claim_id
                AND d.cycle=s.cycle AND d.step_number=s.step_number)) THEN
      RETURN NEW;
    END IF;
  END IF;
  IF NEW.status='draft' AND OLD.status IN ('approved','rejected')
      AND NEW.current_revision=OLD.current_revision+1
      AND NEW.current_cycle=OLD.current_cycle
      AND EXISTS (SELECT 1 FROM hr.expense_claim_revision r
        WHERE r.company_id=NEW.company_id AND r.claim_id=NEW.id
          AND r.revision=NEW.current_revision AND r.created_by=hr.actor_id())
      AND hr.expense_claim_employee_access(NEW.company_id,NEW.employee_id,'expense.claim.submit') THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'expense claim transition is not authorized' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_workflow() FROM PUBLIC;
DROP TRIGGER expense_claim_draft_guard ON hr.expense_claim;
CREATE TRIGGER expense_claim_workflow_guard BEFORE INSERT OR UPDATE ON hr.expense_claim
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_workflow();

CREATE OR REPLACE FUNCTION hr.guard_expense_claim_revision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE claim_status text; current_revision integer;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'expense revision actor or operation mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT status,current_revision INTO claim_status,current_revision FROM hr.expense_claim
    WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
      AND id=NEW.claim_id FOR UPDATE;
  IF NOT FOUND OR claim_status NOT IN ('draft','approved','rejected')
      OR NOT (NEW.revision=current_revision+1
        OR (claim_status='draft' AND current_revision=1 AND NEW.revision=1
          AND NOT EXISTS (SELECT 1 FROM hr.expense_claim_revision prior
            WHERE prior.company_id=NEW.company_id AND prior.claim_id=NEW.claim_id))) THEN
    RAISE EXCEPTION 'expense claim revision conflict' USING ERRCODE='P0409';
  END IF;
  IF NEW.cost_center_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.organization_unit u WHERE u.company_id=NEW.company_id
      AND u.id=NEW.cost_center_id AND u.kind='cost_center' AND u.archived_at IS NULL) THEN
    RAISE EXCEPTION 'expense claim cost center unavailable' USING ERRCODE='P0409';
  END IF;
  IF NOT hr.expense_claim_employee_access(NEW.company_id,NEW.employee_id,'expense.claim.submit') THEN
    RAISE EXCEPTION 'expense claim submit scope denied' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;

CREATE FUNCTION hr.guard_expense_claim_review_cycle()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE claim_row hr.expense_claim%ROWTYPE; policy_row hr.expense_claim_review_policy%ROWTYPE;
BEGIN
  SELECT * INTO claim_row FROM hr.expense_claim WHERE company_id=NEW.company_id
    AND employee_id=NEW.employee_id AND id=NEW.claim_id FOR UPDATE;
  IF NOT FOUND OR NEW.revision<>claim_row.current_revision
      OR NEW.cycle<>claim_row.current_cycle+1
      OR NEW.branch_id IS DISTINCT FROM claim_row.branch_id_at_submission
      OR NEW.submitted_by IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR claim_row.status NOT IN ('draft','rejected') THEN
    RAISE EXCEPTION 'expense claim review cycle conflict' USING ERRCODE='P0409';
  END IF;
  SELECT * INTO policy_row FROM hr.expense_claim_review_policy p
    WHERE p.company_id=NEW.company_id AND p.id=NEW.policy_id
      AND p.branch_id IS NOT DISTINCT FROM NEW.branch_id AND p.active;
  IF NOT FOUND OR NEW.policy_version<>policy_row.version
      OR NEW.reviewer_user_ids IS DISTINCT FROM policy_row.reviewer_user_ids
      OR NEW.submitted_by=ANY(NEW.reviewer_user_ids) THEN
    RAISE EXCEPTION 'expense claim review configuration unavailable' USING ERRCODE='23514';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM hr.expense_claim_revision r
      JOIN hr.expense_claim_category cat ON cat.company_id=r.company_id
        AND cat.id=r.category_id AND cat.branch_id IS NOT DISTINCT FROM NEW.branch_id
        AND cat.active
      JOIN hr.expense_claim_currency cur ON cur.company_id=r.company_id
        AND cur.currency=r.currency AND cur.branch_id IS NOT DISTINCT FROM NEW.branch_id
        AND cur.active
      WHERE r.company_id=NEW.company_id AND r.employee_id=NEW.employee_id
        AND r.claim_id=NEW.claim_id AND r.revision=NEW.revision) THEN
    RAISE EXCEPTION 'expense claim category or currency configuration unavailable' USING ERRCODE='23514';
  END IF;
  IF NOT hr.expense_claim_employee_access(NEW.company_id,NEW.employee_id,'expense.claim.submit') THEN
    RAISE EXCEPTION 'expense claim submit scope denied' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_review_cycle() FROM PUBLIC;
CREATE TRIGGER expense_claim_review_cycle_guard BEFORE INSERT ON hr.expense_claim_review_cycle
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_review_cycle();

CREATE FUNCTION hr.guard_expense_claim_review_step()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE reviewer_ids uuid[];
BEGIN
  SELECT reviewer_user_ids INTO reviewer_ids FROM hr.expense_claim_review_cycle c
    WHERE c.company_id=NEW.company_id AND c.claim_id=NEW.claim_id AND c.cycle=NEW.cycle;
  IF NOT FOUND OR NEW.step_number<1 OR NEW.step_number>cardinality(reviewer_ids)
      OR reviewer_ids[NEW.step_number] IS DISTINCT FROM NEW.reviewer_user_id THEN
    RAISE EXCEPTION 'expense review step snapshot mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_review_step() FROM PUBLIC;
CREATE TRIGGER expense_claim_review_step_guard BEFORE INSERT ON hr.expense_claim_review_step
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_review_step();

CREATE FUNCTION hr.open_expense_claim_review_cycle(
  p_company uuid,p_employee uuid,p_claim uuid,p_revision integer,p_cycle integer,p_branch uuid
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  claim_row hr.expense_claim%ROWTYPE;
  policy_id uuid;
  policy_version integer;
  reviewer_ids uuid[];
  step_no integer;
BEGIN
  IF NOT hr.expense_claim_employee_access(p_company,p_employee,'expense.claim.submit') THEN
    RAISE EXCEPTION 'expense claim submit scope denied' USING ERRCODE='42501';
  END IF;
  SELECT * INTO claim_row FROM hr.expense_claim c
    WHERE c.company_id=p_company AND c.employee_id=p_employee AND c.id=p_claim FOR UPDATE;
  IF NOT FOUND OR claim_row.current_revision<>p_revision
      OR claim_row.current_cycle+1<>p_cycle
      OR claim_row.branch_id_at_submission IS DISTINCT FROM p_branch
      OR claim_row.status NOT IN ('draft','rejected') THEN
    RAISE EXCEPTION 'expense claim review cycle conflict' USING ERRCODE='P0409';
  END IF;

  SELECT p.id,p.version,p.reviewer_user_ids
    INTO policy_id,policy_version,reviewer_ids
    FROM hr.expense_claim_review_policy p
    JOIN hr.expense_claim_revision r ON r.company_id=p.company_id
      AND r.employee_id=p_employee AND r.claim_id=p_claim AND r.revision=p_revision
    JOIN hr.expense_claim_category cat ON cat.company_id=r.company_id
      AND cat.id=r.category_id AND cat.branch_id IS NOT DISTINCT FROM p_branch AND cat.active
    JOIN hr.expense_claim_currency cur ON cur.company_id=r.company_id
      AND cur.currency=r.currency AND cur.branch_id IS NOT DISTINCT FROM p_branch AND cur.active
    WHERE p.company_id=p_company AND p.branch_id IS NOT DISTINCT FROM p_branch AND p.active
    FOR UPDATE OF p,cat,cur;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'expense claim category, currency, or policy unavailable' USING ERRCODE='P0409';
  END IF;
  IF hr.actor_id()=ANY(reviewer_ids) THEN
    RAISE EXCEPTION 'submitter cannot review expense claim' USING ERRCODE='P0409';
  END IF;

  INSERT INTO hr.expense_claim_review_cycle(company_id,employee_id,claim_id,revision,cycle,
      branch_id,policy_id,policy_version,reviewer_user_ids,submitted_by,status,operation_id)
    VALUES(p_company,p_employee,p_claim,p_revision,p_cycle,p_branch,policy_id,policy_version,
      reviewer_ids,hr.actor_id(),'pending',NULLIF(current_setting('hr.operation_id',true),'')::uuid);
  FOR step_no IN 1..cardinality(reviewer_ids) LOOP
    INSERT INTO hr.expense_claim_review_step(company_id,employee_id,claim_id,cycle,
      step_number,reviewer_user_id)
    VALUES(p_company,p_employee,p_claim,p_cycle,step_no,reviewer_ids[step_no]);
  END LOOP;
END
$$;
REVOKE ALL ON FUNCTION hr.open_expense_claim_review_cycle(uuid,uuid,uuid,integer,integer,uuid) FROM PUBLIC;

CREATE FUNCTION hr.guard_expense_claim_review_decision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE current_step integer; next_reviewer uuid;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'expense review decisions are append only' USING ERRCODE='42501';
  END IF;
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'expense review decision actor/operation mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT s.step_number,s.reviewer_user_id INTO current_step,next_reviewer
  FROM hr.expense_claim_review_cycle c JOIN hr.expense_claim_review_step s
    ON s.company_id=c.company_id AND s.claim_id=c.claim_id AND s.cycle=c.cycle
  WHERE c.company_id=NEW.company_id AND c.claim_id=NEW.claim_id
    AND c.cycle=NEW.cycle AND c.status='pending'
    AND s.step_number=(SELECT min(n.step_number) FROM hr.expense_claim_review_step n
      WHERE n.company_id=c.company_id AND n.claim_id=c.claim_id AND n.cycle=c.cycle
        AND NOT EXISTS (SELECT 1 FROM hr.expense_claim_review_decision d
          WHERE d.company_id=n.company_id AND d.claim_id=n.claim_id
            AND d.cycle=n.cycle AND d.step_number=n.step_number));
  IF NOT FOUND OR NEW.step_number<>current_step OR next_reviewer IS DISTINCT FROM NEW.actor_id
      OR EXISTS (SELECT 1 FROM hr.expense_claim_review_cycle c
        WHERE c.company_id=NEW.company_id AND c.claim_id=NEW.claim_id
          AND c.cycle=NEW.cycle AND c.submitted_by=NEW.actor_id) THEN
    RAISE EXCEPTION 'expense review step unauthorized' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_review_decision() FROM PUBLIC;
CREATE TRIGGER expense_claim_review_decision_guard BEFORE INSERT OR UPDATE OR DELETE
  ON hr.expense_claim_review_decision FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_review_decision();

CREATE OR REPLACE FUNCTION hr.guard_expense_claim_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE claim_status text; claim_version integer; claim_revision integer; claim_cycle integer;
BEGIN
  IF TG_OP<>'INSERT' OR NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'expense claim event actor/operation mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT status,version,current_revision,current_cycle INTO claim_status,claim_version,claim_revision,claim_cycle
    FROM hr.expense_claim WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
      AND id=NEW.claim_id;
  IF NOT FOUND OR NEW.version<>claim_version THEN
    RAISE EXCEPTION 'expense claim event version mismatch' USING ERRCODE='P0409';
  END IF;
  IF (NEW.event='draft_created' AND (claim_version<>1 OR claim_status<>'draft' OR NOT EXISTS (
      SELECT 1 FROM hr.expense_claim_revision r WHERE r.company_id=NEW.company_id
        AND r.claim_id=NEW.claim_id AND r.revision=1 AND r.created_by=NEW.actor_id
        AND r.operation_id=NEW.operation_id)))
    OR (NEW.event='draft_revised' AND (claim_status<>'draft' OR NOT EXISTS (
      SELECT 1 FROM hr.expense_claim_revision r WHERE r.company_id=NEW.company_id
        AND r.claim_id=NEW.claim_id AND r.revision=claim_revision
        AND r.created_by=NEW.actor_id AND r.operation_id=NEW.operation_id)))
    OR (NEW.event='withdrawn' AND claim_status<>'withdrawn')
    OR (NEW.event IN ('submitted','resubmitted') AND (claim_status<>'submitted' OR NOT EXISTS (
      SELECT 1 FROM hr.expense_claim_review_cycle c WHERE c.company_id=NEW.company_id
        AND c.claim_id=NEW.claim_id AND c.revision=claim_revision AND c.cycle=claim_cycle
        AND c.status='pending' AND c.submitted_by=NEW.actor_id AND c.operation_id=NEW.operation_id)))
    OR (NEW.event='review_approved' AND (claim_status<>'submitted' OR NOT EXISTS (
      SELECT 1 FROM hr.expense_claim_review_decision d JOIN hr.expense_claim_review_cycle c
        ON c.company_id=d.company_id AND c.claim_id=d.claim_id AND c.cycle=d.cycle
      WHERE d.company_id=NEW.company_id AND d.claim_id=NEW.claim_id AND d.cycle=claim_cycle
        AND c.status='pending' AND d.actor_id=NEW.actor_id AND d.operation_id=NEW.operation_id
        AND d.decision='approve') OR NOT EXISTS (
      SELECT 1 FROM hr.expense_claim_review_step s WHERE s.company_id=NEW.company_id
        AND s.claim_id=NEW.claim_id AND s.cycle=claim_cycle AND NOT EXISTS (
          SELECT 1 FROM hr.expense_claim_review_decision d WHERE d.company_id=s.company_id
            AND d.claim_id=s.claim_id AND d.cycle=s.cycle AND d.step_number=s.step_number))))
    OR (NEW.event='approved' AND (claim_status<>'approved' OR NOT EXISTS (
      SELECT 1 FROM hr.expense_claim_review_cycle c WHERE c.company_id=NEW.company_id
        AND c.claim_id=NEW.claim_id AND c.cycle=claim_cycle AND c.status='approved')
      OR NOT EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
        JOIN hr.expense_claim_review_decision d ON d.company_id=s.company_id
          AND d.claim_id=s.claim_id AND d.cycle=s.cycle AND d.step_number=s.step_number
        WHERE s.company_id=NEW.company_id AND s.claim_id=NEW.claim_id AND s.cycle=claim_cycle
          AND s.step_number=(SELECT max(last.step_number) FROM hr.expense_claim_review_step last
            WHERE last.company_id=NEW.company_id AND last.claim_id=NEW.claim_id AND last.cycle=claim_cycle)
          AND d.actor_id=NEW.actor_id AND d.operation_id=NEW.operation_id AND d.decision='approve')))
    OR (NEW.event='rejected' AND (claim_status<>'rejected' OR NOT EXISTS (
      SELECT 1 FROM hr.expense_claim_review_cycle c WHERE c.company_id=NEW.company_id
        AND c.claim_id=NEW.claim_id AND c.cycle=claim_cycle AND c.status='rejected')
      OR NOT EXISTS (
      SELECT 1 FROM hr.expense_claim_review_decision d WHERE d.company_id=NEW.company_id
        AND d.claim_id=NEW.claim_id AND d.cycle=claim_cycle AND d.actor_id=NEW.actor_id
        AND d.operation_id=NEW.operation_id AND d.decision='reject')))
    OR (NEW.event='corrected' AND (claim_status<>'draft' OR NOT EXISTS (
      SELECT 1 FROM hr.expense_claim_revision r WHERE r.company_id=NEW.company_id
        AND r.claim_id=NEW.claim_id AND r.revision=claim_revision
        AND r.created_by=NEW.actor_id AND r.operation_id=NEW.operation_id))) THEN
    RAISE EXCEPTION 'expense claim event conflicts with workflow state' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION hr.guard_expense_claim_state_checkpoint()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM hr.expense_claim_revision r
      WHERE r.company_id=NEW.company_id AND r.employee_id=NEW.employee_id
        AND r.claim_id=NEW.id AND r.revision=NEW.current_revision)
    OR NOT EXISTS (SELECT 1 FROM hr.expense_claim_event e
      WHERE e.company_id=NEW.company_id AND e.employee_id=NEW.employee_id
        AND e.claim_id=NEW.id AND e.version=NEW.version)
    OR (NEW.status='submitted' AND NOT EXISTS (SELECT 1 FROM hr.expense_claim_review_cycle c
      WHERE c.company_id=NEW.company_id AND c.employee_id=NEW.employee_id
        AND c.claim_id=NEW.id AND c.revision=NEW.current_revision AND c.cycle=NEW.current_cycle)) THEN
    RAISE EXCEPTION 'expense claim checkpoint missing' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;

CREATE FUNCTION hr.guard_expense_claim_config_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE current_version integer;
BEGIN
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'expense config event actor/operation mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.resource_type='category' THEN
    SELECT version INTO current_version FROM hr.expense_claim_category
      WHERE company_id=NEW.company_id AND id=NEW.resource_id;
  ELSIF NEW.resource_type='currency' THEN
    SELECT version INTO current_version FROM hr.expense_claim_currency
      WHERE company_id=NEW.company_id AND id=NEW.resource_id;
  ELSE
    SELECT version INTO current_version FROM hr.expense_claim_review_policy
      WHERE company_id=NEW.company_id AND id=NEW.resource_id;
  END IF;
  IF current_version IS DISTINCT FROM NEW.version THEN
    RAISE EXCEPTION 'expense config event version mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_config_event() FROM PUBLIC;
CREATE TRIGGER expense_claim_config_event_guard BEFORE INSERT ON hr.expense_claim_config_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_config_event();

CREATE FUNCTION hr.ensure_expense_claim_config_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE resource text; resource_identifier uuid; resource_version integer;
BEGIN
  resource:=CASE TG_TABLE_NAME
    WHEN 'expense_claim_category' THEN 'category'
    WHEN 'expense_claim_currency' THEN 'currency'
    ELSE 'review_policy' END;
  resource_identifier:=NEW.id;
  resource_version:=NEW.version;
  IF NOT EXISTS (SELECT 1 FROM hr.expense_claim_config_event e
      WHERE e.company_id=NEW.company_id AND e.resource_type=resource
        AND e.resource_id=resource_identifier
        AND e.version=resource_version) THEN
    RAISE EXCEPTION 'expense configuration update requires config event' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.ensure_expense_claim_config_event() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER expense_claim_category_event_presence
  AFTER INSERT OR UPDATE ON hr.expense_claim_category DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.ensure_expense_claim_config_event();
CREATE CONSTRAINT TRIGGER expense_claim_currency_event_presence
  AFTER INSERT OR UPDATE ON hr.expense_claim_currency DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.ensure_expense_claim_config_event();
CREATE CONSTRAINT TRIGGER expense_claim_policy_event_presence
  AFTER INSERT OR UPDATE ON hr.expense_claim_review_policy DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.ensure_expense_claim_config_event();

CREATE FUNCTION hr.reject_expense_claim_config_history_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'expense configuration history is append only' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.reject_expense_claim_config_history_mutation() FROM PUBLIC;
CREATE TRIGGER expense_claim_config_event_immutable BEFORE UPDATE OR DELETE
  ON hr.expense_claim_config_event FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_config_history_mutation();
CREATE TRIGGER expense_claim_review_cycle_immutable BEFORE UPDATE OR DELETE
  ON hr.expense_claim_review_cycle FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_config_history_mutation();
CREATE TRIGGER expense_claim_review_step_immutable BEFORE UPDATE OR DELETE
  ON hr.expense_claim_review_step FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_config_history_mutation();
CREATE TRIGGER expense_claim_review_decision_immutable BEFORE UPDATE OR DELETE
  ON hr.expense_claim_review_decision FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_config_history_mutation();

DROP TRIGGER expense_claim_review_cycle_immutable ON hr.expense_claim_review_cycle;
CREATE FUNCTION hr.guard_expense_claim_review_cycle_update()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'expense review cycle history is append only' USING ERRCODE='42501';
  END IF;
  IF NEW.company_id IS DISTINCT FROM OLD.company_id OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
      OR NEW.claim_id IS DISTINCT FROM OLD.claim_id OR NEW.revision IS DISTINCT FROM OLD.revision
      OR NEW.cycle IS DISTINCT FROM OLD.cycle OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
      OR NEW.policy_id IS DISTINCT FROM OLD.policy_id OR NEW.policy_version IS DISTINCT FROM OLD.policy_version
      OR NEW.reviewer_user_ids IS DISTINCT FROM OLD.reviewer_user_ids
      OR NEW.submitted_by IS DISTINCT FROM OLD.submitted_by OR NEW.operation_id IS DISTINCT FROM OLD.operation_id
      OR NEW.submitted_at IS DISTINCT FROM OLD.submitted_at OR OLD.status<>'pending'
      OR NEW.status NOT IN ('approved','rejected') THEN
    RAISE EXCEPTION 'expense review cycle update conflict' USING ERRCODE='P0409';
  END IF;
  IF NEW.status='rejected' AND NOT EXISTS (SELECT 1 FROM hr.expense_claim_review_decision d
      WHERE d.company_id=NEW.company_id AND d.claim_id=NEW.claim_id AND d.cycle=NEW.cycle
        AND d.decision='reject' AND d.actor_id=hr.actor_id()
        AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid) THEN
    RAISE EXCEPTION 'rejected cycle needs the current reviewer decision' USING ERRCODE='P0409';
  END IF;
  IF NEW.status='approved' AND EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
      WHERE s.company_id=NEW.company_id AND s.claim_id=NEW.claim_id AND s.cycle=NEW.cycle
        AND NOT EXISTS (SELECT 1 FROM hr.expense_claim_review_decision d
          WHERE d.company_id=s.company_id AND d.claim_id=s.claim_id
            AND d.cycle=s.cycle AND d.step_number=s.step_number AND d.decision='approve')) THEN
    RAISE EXCEPTION 'all review steps must approve the cycle' USING ERRCODE='P0409';
  END IF;
  IF NEW.status='approved' AND NOT EXISTS (SELECT 1 FROM hr.expense_claim_review_step s
      JOIN hr.expense_claim_review_decision d ON d.company_id=s.company_id
        AND d.claim_id=s.claim_id AND d.cycle=s.cycle AND d.step_number=s.step_number
      WHERE s.company_id=NEW.company_id AND s.claim_id=NEW.claim_id AND s.cycle=NEW.cycle
        AND s.step_number=(SELECT max(last.step_number) FROM hr.expense_claim_review_step last
          WHERE last.company_id=NEW.company_id AND last.claim_id=NEW.claim_id AND last.cycle=NEW.cycle)
        AND d.actor_id=hr.actor_id() AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
        AND d.decision='approve') THEN
    RAISE EXCEPTION 'final approval must match the last reviewer' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_review_cycle_update() FROM PUBLIC;
CREATE TRIGGER expense_claim_review_cycle_update_guard BEFORE UPDATE OR DELETE
  ON hr.expense_claim_review_cycle FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_review_cycle_update();

REVOKE ALL ON FUNCTION hr.expense_claim_user_has_permission(uuid,uuid,uuid,text),
  hr.expense_claim_config_access(uuid,uuid) FROM PUBLIC;
REVOKE UPDATE,DELETE ON hr.expense_claim_category,hr.expense_claim_currency,
  hr.expense_claim_review_policy,hr.expense_claim_config_event,
  hr.expense_claim_review_cycle,hr.expense_claim_review_step,
  hr.expense_claim_review_decision FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim_category,hr.expense_claim_currency,hr.expense_claim_review_policy,hr.expense_claim_config_event TO hrpro_api';
    EXECUTE 'GRANT UPDATE(code,active,label_ar,label_en,label_fr,version,updated_by,updated_at) ON hr.expense_claim_category TO hrpro_api';
    EXECUTE 'GRANT UPDATE(active,version,updated_by,updated_at) ON hr.expense_claim_currency TO hrpro_api';
    EXECUTE 'GRANT UPDATE(reviewer_user_ids,active,version,updated_by,updated_at) ON hr.expense_claim_review_policy TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim_review_cycle,hr.expense_claim_review_step,hr.expense_claim_review_decision TO hrpro_api';
    EXECUTE 'GRANT UPDATE(status) ON hr.expense_claim_review_cycle TO hrpro_api';
    EXECUTE 'GRANT UPDATE(status,version,current_revision,current_cycle,updated_at) ON hr.expense_claim TO hrpro_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.expense_claim_config_event_id_seq TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_user_has_permission(uuid,uuid,uuid,text),hr.expense_claim_config_access(uuid,uuid) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_actor_on_cycle(uuid,uuid,integer) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_workflow_employee_access(uuid,uuid,text) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.open_expense_claim_review_cycle(uuid,uuid,uuid,integer,integer,uuid) TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.expense_claim_config_event,hr.expense_claim_review_step,hr.expense_claim_review_decision FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim_category,hr.expense_claim_currency,hr.expense_claim_review_policy,hr.expense_claim_config_event TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(code,active,label_ar,label_en,label_fr,version,updated_by,updated_at) ON hr.expense_claim_category TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(active,version,updated_by,updated_at) ON hr.expense_claim_currency TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(reviewer_user_ids,active,version,updated_by,updated_at) ON hr.expense_claim_review_policy TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim_review_cycle,hr.expense_claim_review_step,hr.expense_claim_review_decision TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(status) ON hr.expense_claim_review_cycle TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(status,version,current_revision,current_cycle,updated_at) ON hr.expense_claim TO hr_dev_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.expense_claim_config_event_id_seq TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_user_has_permission(uuid,uuid,uuid,text),hr.expense_claim_config_access(uuid,uuid) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_actor_on_cycle(uuid,uuid,integer) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.expense_claim_workflow_employee_access(uuid,uuid,text) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.open_expense_claim_review_cycle(uuid,uuid,uuid,integer,integer,uuid) TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.expense_claim_config_event,hr.expense_claim_review_step,hr.expense_claim_review_decision FROM hr_dev_api';
  END IF;
END
$$;
