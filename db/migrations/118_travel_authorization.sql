-- F43 travel authorization requests and configurable approval policies.
-- Additive only: actual expenses and settlement remain in F42/#220.

CREATE TABLE hr.travel_approval_policy (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  branch_id uuid,
  reviewer_user_ids uuid[] NOT NULL,
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id) DEFAULT hr.actor_id(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  CHECK (cardinality(reviewer_user_ids) BETWEEN 2 AND 16)
);
CREATE UNIQUE INDEX travel_approval_policy_company_unique
  ON hr.travel_approval_policy(company_id) WHERE branch_id IS NULL;
CREATE UNIQUE INDEX travel_approval_policy_branch_unique
  ON hr.travel_approval_policy(company_id,branch_id) WHERE branch_id IS NOT NULL;

CREATE TABLE hr.travel_policy_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  policy_id uuid NOT NULL,
  branch_id uuid,
  reviewer_user_ids uuid[] NOT NULL,
  version integer NOT NULL CHECK (version>0),
  event text NOT NULL CHECK (event IN ('policy_created','policy_updated')),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,policy_id,version),
  FOREIGN KEY(company_id,policy_id)
    REFERENCES hr.travel_approval_policy(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id)
);

CREATE TABLE hr.travel_request (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL,
  branch_id uuid,
  destination text NOT NULL CHECK (length(btrim(destination)) BETWEEN 1 AND 240),
  business_purpose text NOT NULL CHECK (length(btrim(business_purpose)) BETWEEN 1 AND 4000),
  departure_on date NOT NULL,
  return_on date NOT NULL,
  project_id uuid,
  cost_center_id uuid,
  estimated_amount numeric,
  estimated_currency text,
  status text NOT NULL CHECK (status IN (
    'draft','pending_approval','approved','rejected','cancelled'
  )),
  version integer NOT NULL CHECK (version>0),
  current_revision integer NOT NULL CHECK (current_revision>0),
  current_revision_kind text NOT NULL CHECK (current_revision_kind IN (
    'draft','submission','amendment','cancellation'
  )),
  current_policy_id uuid,
  current_policy_version integer,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  submitted_by uuid REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_operation uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,project_id) REFERENCES hr.organization_unit(company_id,id),
  FOREIGN KEY(company_id,cost_center_id) REFERENCES hr.organization_unit(company_id,id),
  FOREIGN KEY(company_id,current_policy_id)
    REFERENCES hr.travel_approval_policy(company_id,id),
  CHECK (return_on>=departure_on),
  CHECK ((estimated_amount IS NULL)=(estimated_currency IS NULL)),
  CHECK (estimated_amount IS NULL OR estimated_amount>=0),
  CHECK (estimated_currency IS NULL OR estimated_currency ~ '^[A-Z]{3}$'),
  CHECK ((current_policy_id IS NULL)=(current_policy_version IS NULL)),
  UNIQUE(company_id,employee_id,id)
);
CREATE INDEX travel_request_scope_status_idx
  ON hr.travel_request(company_id,branch_id,status,created_at DESC,id);
CREATE INDEX travel_request_employee_idx
  ON hr.travel_request(company_id,employee_id,created_at DESC,id);

CREATE TABLE hr.travel_request_revision (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  request_id uuid NOT NULL,
  revision integer NOT NULL CHECK (revision>0),
  revision_kind text NOT NULL CHECK (revision_kind IN (
    'draft','submission','amendment','cancellation'
  )),
  submitted_by uuid REFERENCES hr.app_user(id),
  approval_policy_id uuid,
  approval_policy_version integer,
  destination text NOT NULL,
  business_purpose text NOT NULL,
  departure_on date NOT NULL,
  return_on date NOT NULL,
  branch_id uuid,
  project_id uuid,
  cost_center_id uuid,
  estimated_amount numeric,
  estimated_currency text,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,request_id,revision),
  FOREIGN KEY(company_id,employee_id,request_id)
    REFERENCES hr.travel_request(company_id,employee_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,project_id) REFERENCES hr.organization_unit(company_id,id),
  FOREIGN KEY(company_id,cost_center_id) REFERENCES hr.organization_unit(company_id,id),
  FOREIGN KEY(company_id,approval_policy_id)
    REFERENCES hr.travel_approval_policy(company_id,id),
  UNIQUE(company_id,employee_id,request_id,revision),
  CHECK (return_on>=departure_on),
  CHECK ((approval_policy_id IS NULL)=(approval_policy_version IS NULL)),
  CHECK (revision_kind='draft' OR approval_policy_id IS NOT NULL),
  CHECK ((estimated_amount IS NULL)=(estimated_currency IS NULL)),
  CHECK (estimated_amount IS NULL OR estimated_amount>=0),
  CHECK (estimated_currency IS NULL OR estimated_currency ~ '^[A-Z]{3}$')
);

CREATE TABLE hr.travel_approval_step (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  request_id uuid NOT NULL,
  revision integer NOT NULL,
  step_number smallint NOT NULL CHECK (step_number BETWEEN 1 AND 16),
  reviewer_user_id uuid NOT NULL REFERENCES hr.app_user(id),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,request_id,revision,step_number),
  UNIQUE(company_id,request_id,revision,reviewer_user_id),
  UNIQUE(company_id,employee_id,request_id,revision,step_number),
  FOREIGN KEY(company_id,employee_id,request_id,revision)
    REFERENCES hr.travel_request_revision(company_id,employee_id,request_id,revision)
);

CREATE TABLE hr.travel_approval_decision (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  request_id uuid NOT NULL,
  revision integer NOT NULL,
  step_number smallint NOT NULL,
  decision text NOT NULL CHECK (decision IN ('approved','rejected')),
  reason text,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  decided_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,request_id,revision,step_number),
  FOREIGN KEY(company_id,employee_id,request_id,revision,step_number)
    REFERENCES hr.travel_approval_step(company_id,employee_id,request_id,revision,step_number),
  CHECK ((decision='rejected' AND length(btrim(COALESCE(reason,''))) BETWEEN 1 AND 2000)
      OR (decision='approved' AND reason IS NULL))
);

CREATE TABLE hr.travel_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  request_id uuid NOT NULL,
  version integer NOT NULL CHECK (version>0),
  event text NOT NULL CHECK (event IN (
    'request_created','request_updated','request_submitted','approval_approved',
    'request_approved','request_rejected','request_cancelled',
    'amendment_submitted','amendment_approved','amendment_rejected'
  )),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  details jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(details)='object'),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,request_id,version),
  FOREIGN KEY(company_id,employee_id,request_id)
    REFERENCES hr.travel_request(company_id,employee_id,id)
);
CREATE INDEX travel_event_timeline_idx
  ON hr.travel_event(company_id,request_id,version DESC);

CREATE FUNCTION hr.travel_scope_access(
  p_company uuid,p_branch uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND p_permission IN ('travel.read','travel.manage','travel.review')
    AND CASE WHEN p_branch IS NULL THEN hr.can_access(p_company,p_permission)
      ELSE hr.can_access_branch(p_company,p_branch,p_permission) END
$$;
REVOKE ALL ON FUNCTION hr.travel_scope_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.travel_user_has_permission(
  p_user uuid,p_company uuid,p_branch uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.app_user u JOIN hr.membership m
      ON m.user_id=u.id AND m.company_id=p_company
      WHERE u.id=p_user AND u.disabled_at IS NULL)
    AND p_permission='travel.review'
    AND (
      EXISTS (SELECT 1 FROM hr.permission_grant g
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
          AND u.user_id=p_user AND rp.permission=p_permission))
    )
$$;
REVOKE ALL ON FUNCTION hr.travel_user_has_permission(uuid,uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.travel_eligible_reviewers(p_company uuid,p_branch uuid)
RETURNS TABLE(user_id uuid,username text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT u.id,u.username FROM hr.app_user u
  JOIN hr.membership m ON m.user_id=u.id AND m.company_id=p_company
  WHERE u.disabled_at IS NULL AND hr.travel_user_has_permission(
    u.id,p_company,p_branch,'travel.review')
  ORDER BY u.username,u.id
$$;
REVOKE ALL ON FUNCTION hr.travel_eligible_reviewers(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.travel_manage_branches(p_company uuid)
RETURNS TABLE(id uuid,code text,name_ar text,name_en text,name_fr text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT b.id,b.code,b.name_ar,b.name_en,b.name_fr
  FROM hr.branch b
  WHERE b.company_id=p_company AND b.archived_at IS NULL
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND (hr.can_access(p_company,'travel.manage')
      OR hr.can_access_branch(p_company,b.id,'travel.manage'))
  ORDER BY b.code,b.id
$$;
REVOKE ALL ON FUNCTION hr.travel_manage_branches(uuid) FROM PUBLIC;

CREATE FUNCTION hr.guard_travel_policy()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  reviewer uuid;
  permission_ok boolean;
BEGIN
  IF NEW.branch_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.branch b WHERE b.company_id=NEW.company_id
      AND b.id=NEW.branch_id AND b.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'travel policy branch unavailable' USING ERRCODE='23514';
  END IF;
  IF cardinality(NEW.reviewer_user_ids)<2 OR cardinality(NEW.reviewer_user_ids)>16
      OR (SELECT count(DISTINCT x) FROM unnest(NEW.reviewer_user_ids) x)
        <>cardinality(NEW.reviewer_user_ids) THEN
    RAISE EXCEPTION 'travel policy needs distinct reviewers' USING ERRCODE='23514';
  END IF;
  FOREACH reviewer IN ARRAY NEW.reviewer_user_ids LOOP
    IF NOT EXISTS (SELECT 1 FROM hr.app_user u JOIN hr.membership m
        ON m.user_id=u.id AND m.company_id=NEW.company_id
        WHERE u.id=reviewer AND u.disabled_at IS NULL) THEN
      RAISE EXCEPTION 'travel reviewer is inactive or outside company' USING ERRCODE='23514';
    END IF;
    permission_ok := hr.travel_user_has_permission(
      reviewer,NEW.company_id,NEW.branch_id,'travel.review');
    IF NOT permission_ok THEN
      RAISE EXCEPTION 'travel reviewer lacks scoped review permission' USING ERRCODE='23514';
    END IF;
  END LOOP;
  IF TG_OP='INSERT' THEN
    IF NEW.created_by IS DISTINCT FROM hr.actor_id() OR NEW.version<>1 THEN
      RAISE EXCEPTION 'travel policy creation actor/version mismatch' USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.company_id IS DISTINCT FROM OLD.company_id OR NEW.id IS DISTINCT FROM OLD.id
        OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.version<>OLD.version+1
        OR NEW.last_changed_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'travel policy version/scope mismatch' USING ERRCODE='P0409';
    END IF;
    NEW.updated_at:=now();
  END IF;
  NEW.last_changed_by:=hr.actor_id();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_policy() FROM PUBLIC;
CREATE TRIGGER travel_policy_guard BEFORE INSERT OR UPDATE
  ON hr.travel_approval_policy FOR EACH ROW EXECUTE FUNCTION hr.guard_travel_policy();

CREATE FUNCTION hr.guard_travel_policy_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  policy_version integer;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'travel policy events are append only' USING ERRCODE='42501';
  END IF;
  SELECT version INTO policy_version FROM hr.travel_approval_policy p
    WHERE p.company_id=NEW.company_id AND p.id=NEW.policy_id;
  IF NOT FOUND OR NEW.version<>policy_version OR NEW.actor_id<>hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR NOT EXISTS (SELECT 1 FROM hr.travel_approval_policy p
        WHERE p.company_id=NEW.company_id AND p.id=NEW.policy_id
          AND p.branch_id IS NOT DISTINCT FROM NEW.branch_id
          AND p.reviewer_user_ids=NEW.reviewer_user_ids)
      OR (NEW.event='policy_created' AND policy_version<>1)
      OR (NEW.event='policy_updated' AND policy_version<=1) THEN
    RAISE EXCEPTION 'travel policy event actor/version mismatch' USING ERRCODE='P0409';
  END IF;
  NEW.occurred_at:=clock_timestamp();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_policy_event() FROM PUBLIC;
CREATE TRIGGER travel_policy_event_guard BEFORE INSERT OR UPDATE OR DELETE
  ON hr.travel_policy_event FOR EACH ROW EXECUTE FUNCTION hr.guard_travel_policy_event();

CREATE FUNCTION hr.ensure_travel_policy_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM hr.travel_policy_event e
    WHERE e.company_id=NEW.company_id AND e.policy_id=NEW.id
      AND e.version=NEW.version) THEN
    RAISE EXCEPTION 'travel policy change requires event' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.ensure_travel_policy_event() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER travel_policy_event_presence
  AFTER INSERT OR UPDATE ON hr.travel_approval_policy
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
  EXECUTE FUNCTION hr.ensure_travel_policy_event();

CREATE FUNCTION hr.guard_travel_request()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  current_decision text;
  expected_review_status text;
  incomplete_steps boolean;
  amendment_restore_ok boolean := false;
BEGIN
  IF NEW.return_on<NEW.departure_on
      OR (NEW.branch_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM hr.branch b WHERE b.company_id=NEW.company_id
          AND b.id=NEW.branch_id AND b.archived_at IS NULL
      ))
      OR (NEW.project_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM hr.organization_unit u WHERE u.company_id=NEW.company_id
          AND u.id=NEW.project_id AND u.archived_at IS NULL
      ))
      OR (NEW.cost_center_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM hr.organization_unit u WHERE u.company_id=NEW.company_id
          AND u.id=NEW.cost_center_id AND u.kind='cost_center' AND u.archived_at IS NULL
      )) THEN
    RAISE EXCEPTION 'travel fields invalid' USING ERRCODE='23514';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.version<>1 OR NEW.current_revision<>1 OR NEW.status<>'draft'
      OR NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NEW.submitted_by IS NOT NULL
      OR NEW.last_changed_by IS DISTINCT FROM hr.actor_id()
      OR NEW.created_operation IS DISTINCT FROM NULLIF(
        current_setting('hr.operation_id',true),'')::uuid THEN
      RAISE EXCEPTION 'travel request creation actor/version mismatch' USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.id IS DISTINCT FROM OLD.id
        OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
        OR NEW.version<>OLD.version+1
        OR NEW.current_revision NOT BETWEEN OLD.current_revision AND OLD.current_revision+1
        OR NEW.last_changed_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'travel request version/identity mismatch' USING ERRCODE='P0409';
    END IF;
    IF NEW.submitted_by IS DISTINCT FROM OLD.submitted_by
        AND NOT (
          (NEW.current_revision=OLD.current_revision+1
            AND NEW.current_revision_kind IN ('submission','amendment','cancellation')
            AND NEW.submitted_by IS NOT DISTINCT FROM hr.actor_id())
          OR (NEW.current_revision=OLD.current_revision
            AND OLD.status='pending_approval' AND NEW.status='approved'
            AND OLD.current_revision_kind IN ('amendment','cancellation')
            AND EXISTS (SELECT 1 FROM hr.travel_approval_decision d
              WHERE d.company_id=OLD.company_id AND d.request_id=OLD.id
                AND d.employee_id=OLD.employee_id AND d.revision=OLD.current_revision
                AND d.actor_id=hr.actor_id() AND d.decision='rejected'
                AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid)
            AND EXISTS (SELECT 1 FROM hr.travel_request_revision prior
              WHERE prior.company_id=OLD.company_id AND prior.request_id=OLD.id
                AND prior.employee_id=OLD.employee_id
                AND prior.revision=OLD.current_revision-1
                AND prior.submitted_by IS NOT DISTINCT FROM NEW.submitted_by))) THEN
      RAISE EXCEPTION 'travel submitter must be the actor creating an approval revision' USING ERRCODE='P0409';
    END IF;
    IF NOT hr.travel_scope_access(NEW.company_id,NEW.branch_id,'travel.manage') THEN
      SELECT d.decision INTO current_decision FROM hr.travel_approval_decision d
        WHERE d.company_id=OLD.company_id AND d.request_id=OLD.id
          AND d.employee_id=OLD.employee_id AND d.revision=OLD.current_revision
          AND d.actor_id=hr.actor_id()
          AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
      SELECT EXISTS (SELECT 1 FROM hr.travel_approval_step s
        WHERE s.company_id=OLD.company_id AND s.request_id=OLD.id
          AND s.revision=OLD.current_revision AND NOT EXISTS (
            SELECT 1 FROM hr.travel_approval_decision d
              WHERE d.company_id=s.company_id AND d.request_id=s.request_id
                AND d.revision=s.revision AND d.step_number=s.step_number))
        INTO incomplete_steps;
      expected_review_status := CASE
        WHEN current_decision='rejected' AND OLD.current_revision_kind='submission'
          THEN 'rejected'
        WHEN current_decision='rejected' THEN 'approved'
        WHEN current_decision='approved' AND incomplete_steps THEN 'pending_approval'
        WHEN current_decision='approved' AND OLD.current_revision_kind='cancellation'
          THEN 'cancelled'
        WHEN current_decision='approved' THEN 'approved'
        ELSE NULL END;
      IF current_decision='rejected'
          AND OLD.current_revision_kind IN ('amendment','cancellation') THEN
        SELECT EXISTS (SELECT 1 FROM hr.travel_request_revision prior
          WHERE prior.company_id=OLD.company_id AND prior.request_id=OLD.id
            AND prior.employee_id=OLD.employee_id
            AND prior.revision=OLD.current_revision-1
            AND prior.branch_id IS NOT DISTINCT FROM NEW.branch_id
            AND prior.destination=NEW.destination
            AND prior.business_purpose=NEW.business_purpose
            AND prior.departure_on=NEW.departure_on
            AND prior.return_on=NEW.return_on
            AND prior.project_id IS NOT DISTINCT FROM NEW.project_id
            AND prior.cost_center_id IS NOT DISTINCT FROM NEW.cost_center_id
            AND prior.estimated_amount IS NOT DISTINCT FROM NEW.estimated_amount
            AND prior.estimated_currency IS NOT DISTINCT FROM NEW.estimated_currency
            AND prior.submitted_by IS NOT DISTINCT FROM NEW.submitted_by)
          INTO amendment_restore_ok;
      END IF;
      IF NOT hr.travel_scope_access(NEW.company_id,NEW.branch_id,'travel.review')
          OR ((NEW.branch_id IS DISTINCT FROM OLD.branch_id
            OR NEW.destination IS DISTINCT FROM OLD.destination
            OR NEW.business_purpose IS DISTINCT FROM OLD.business_purpose
            OR NEW.departure_on IS DISTINCT FROM OLD.departure_on
            OR NEW.return_on IS DISTINCT FROM OLD.return_on
            OR NEW.project_id IS DISTINCT FROM OLD.project_id
            OR NEW.cost_center_id IS DISTINCT FROM OLD.cost_center_id
            OR NEW.estimated_amount IS DISTINCT FROM OLD.estimated_amount
            OR NEW.estimated_currency IS DISTINCT FROM OLD.estimated_currency)
            AND NOT amendment_restore_ok)
          OR NEW.current_revision IS DISTINCT FROM OLD.current_revision
          OR NEW.current_revision_kind IS DISTINCT FROM OLD.current_revision_kind
          OR NEW.current_policy_id IS DISTINCT FROM OLD.current_policy_id
          OR NEW.current_policy_version IS DISTINCT FROM OLD.current_policy_version
          OR OLD.status<>'pending_approval'
          OR expected_review_status IS NULL
          OR NEW.status IS DISTINCT FROM expected_review_status THEN
        RAISE EXCEPTION 'travel reviewer may only apply own pending decision' USING ERRCODE='42501';
      END IF;
    END IF;
    IF NOT ((OLD.status='draft' AND NEW.status IN ('draft','pending_approval','cancelled'))
      OR (OLD.status='pending_approval' AND NEW.status IN
        ('pending_approval','approved','rejected','cancelled'))
      OR (OLD.status IN ('approved','rejected') AND NEW.status='pending_approval')
      ) THEN
      RAISE EXCEPTION 'travel request status transition invalid' USING ERRCODE='P0409';
    END IF;
    IF NEW.current_revision=OLD.current_revision
        AND (NEW.branch_id IS DISTINCT FROM OLD.branch_id
          OR NEW.destination IS DISTINCT FROM OLD.destination
          OR NEW.business_purpose IS DISTINCT FROM OLD.business_purpose
          OR NEW.departure_on IS DISTINCT FROM OLD.departure_on
          OR NEW.return_on IS DISTINCT FROM OLD.return_on
          OR NEW.project_id IS DISTINCT FROM OLD.project_id
          OR NEW.cost_center_id IS DISTINCT FROM OLD.cost_center_id
          OR NEW.estimated_amount IS DISTINCT FROM OLD.estimated_amount
          OR NEW.estimated_currency IS DISTINCT FROM OLD.estimated_currency)
        AND NOT amendment_restore_ok THEN
      RAISE EXCEPTION 'travel details require a new revision' USING ERRCODE='P0409';
    END IF;
    IF NEW.status='approved' AND OLD.status='pending_approval'
        AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
          WHERE d.company_id=OLD.company_id AND d.request_id=OLD.id
            AND d.revision=OLD.current_revision AND d.decision='rejected')
        AND EXISTS (SELECT 1 FROM hr.travel_approval_step s
          WHERE s.company_id=OLD.company_id AND s.request_id=OLD.id
            AND s.revision=OLD.current_revision AND NOT EXISTS (
              SELECT 1 FROM hr.travel_approval_decision d
                WHERE d.company_id=s.company_id AND d.request_id=s.request_id
                  AND d.revision=s.revision AND d.step_number=s.step_number
                  AND d.decision='approved')) THEN
      RAISE EXCEPTION 'travel request cannot be approved before all steps' USING ERRCODE='P0409';
    END IF;
    IF NEW.status='rejected' AND NOT EXISTS (
      SELECT 1 FROM hr.travel_approval_decision d WHERE d.company_id=OLD.company_id
        AND d.request_id=OLD.id AND d.revision=OLD.current_revision
        AND d.decision='rejected') THEN
      RAISE EXCEPTION 'travel request rejection requires a decision' USING ERRCODE='P0409';
    END IF;
    IF NEW.status='cancelled' AND OLD.status='pending_approval'
        AND OLD.current_revision_kind='cancellation'
        AND EXISTS (SELECT 1 FROM hr.travel_approval_step s
          WHERE s.company_id=OLD.company_id AND s.request_id=OLD.id
            AND s.revision=OLD.current_revision AND NOT EXISTS (
              SELECT 1 FROM hr.travel_approval_decision d
                WHERE d.company_id=s.company_id AND d.request_id=s.request_id
                  AND d.revision=s.revision AND d.step_number=s.step_number
                  AND d.decision='approved')) THEN
      RAISE EXCEPTION 'travel cancellation requires all approvals' USING ERRCODE='P0409';
    END IF;
    NEW.updated_at:=now();
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_request() FROM PUBLIC;
CREATE TRIGGER travel_request_guard BEFORE INSERT OR UPDATE
  ON hr.travel_request FOR EACH ROW EXECUTE FUNCTION hr.guard_travel_request();
CREATE TRIGGER travel_request_no_delete BEFORE DELETE ON hr.travel_request
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();

CREATE FUNCTION hr.guard_travel_revision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  request_revision integer;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'travel revision is append only' USING ERRCODE='42501';
  END IF;
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR NOT EXISTS (SELECT 1 FROM hr.travel_request r
        WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id
          AND r.employee_id=NEW.employee_id
          AND r.current_revision=NEW.revision
          AND r.current_revision_kind=NEW.revision_kind
          AND r.submitted_by IS NOT DISTINCT FROM NEW.submitted_by
          AND r.current_policy_id IS NOT DISTINCT FROM NEW.approval_policy_id
          AND r.current_policy_version IS NOT DISTINCT FROM NEW.approval_policy_version
          AND r.destination=NEW.destination
          AND r.business_purpose=NEW.business_purpose
          AND r.departure_on=NEW.departure_on AND r.return_on=NEW.return_on
          AND r.branch_id IS NOT DISTINCT FROM NEW.branch_id
          AND r.project_id IS NOT DISTINCT FROM NEW.project_id
          AND r.cost_center_id IS NOT DISTINCT FROM NEW.cost_center_id
          AND r.estimated_amount IS NOT DISTINCT FROM NEW.estimated_amount
          AND r.estimated_currency IS NOT DISTINCT FROM NEW.estimated_currency) THEN
    RAISE EXCEPTION 'travel revision does not match current request' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_revision() FROM PUBLIC;
CREATE TRIGGER travel_revision_guard BEFORE INSERT OR UPDATE OR DELETE
  ON hr.travel_request_revision FOR EACH ROW EXECUTE FUNCTION hr.guard_travel_revision();

CREATE FUNCTION hr.ensure_travel_current_revision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM hr.travel_request_revision r
    WHERE r.company_id=NEW.company_id AND r.employee_id=NEW.employee_id
      AND r.request_id=NEW.id AND r.revision=NEW.current_revision
      AND r.revision_kind=NEW.current_revision_kind) THEN
    RAISE EXCEPTION 'travel request revision snapshot missing' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.ensure_travel_current_revision() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER travel_request_revision_presence
  AFTER INSERT OR UPDATE ON hr.travel_request
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
  EXECUTE FUNCTION hr.ensure_travel_current_revision();

CREATE FUNCTION hr.guard_travel_step()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  request_row hr.travel_request%ROWTYPE;
  policy_row hr.travel_approval_policy%ROWTYPE;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'travel approval steps are immutable' USING ERRCODE='42501';
  END IF;
  SELECT * INTO request_row FROM hr.travel_request r
    WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id
      AND r.employee_id=NEW.employee_id;
  SELECT * INTO policy_row FROM hr.travel_approval_policy p
    WHERE p.company_id=request_row.company_id AND p.id=request_row.current_policy_id;
  IF NOT FOUND OR NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR request_row.status<>'pending_approval'
      OR request_row.current_revision<>NEW.revision
      OR NEW.step_number>cardinality(policy_row.reviewer_user_ids)
      OR policy_row.reviewer_user_ids[NEW.step_number] IS DISTINCT FROM NEW.reviewer_user_id
      OR request_row.submitted_by IS NULL
      OR NEW.reviewer_user_id=request_row.submitted_by
      OR NOT EXISTS (SELECT 1 FROM hr.app_user u JOIN hr.membership m
        ON m.user_id=u.id AND m.company_id=NEW.company_id
        WHERE u.id=NEW.reviewer_user_id AND u.disabled_at IS NULL)
      OR NOT hr.travel_user_has_permission(NEW.reviewer_user_id,NEW.company_id,
        request_row.branch_id,'travel.review') THEN
    RAISE EXCEPTION 'travel approval step invalid' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_step() FROM PUBLIC;
CREATE TRIGGER travel_step_guard BEFORE INSERT OR UPDATE OR DELETE
  ON hr.travel_approval_step FOR EACH ROW EXECUTE FUNCTION hr.guard_travel_step();

CREATE FUNCTION hr.guard_travel_decision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  expected_reviewer uuid;
  request_status text;
  request_revision integer;
  submitter uuid;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'travel approval decisions are append only' USING ERRCODE='42501';
  END IF;
  SELECT s.reviewer_user_id INTO expected_reviewer
    FROM hr.travel_approval_step s
    WHERE s.company_id=NEW.company_id AND s.request_id=NEW.request_id
      AND s.revision=NEW.revision AND s.step_number=NEW.step_number;
  SELECT r.status,r.current_revision,r.submitted_by
    INTO request_status,request_revision,submitter
    FROM hr.travel_request r WHERE r.company_id=NEW.company_id
      AND r.id=NEW.request_id AND r.employee_id=NEW.employee_id;
  IF NOT FOUND OR expected_reviewer IS DISTINCT FROM hr.actor_id()
      OR NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR request_status<>'pending_approval' OR request_revision<>NEW.revision
      OR submitter IS NULL OR submitter=NEW.actor_id
      OR EXISTS (SELECT 1 FROM hr.travel_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.request_id
          AND d.revision=NEW.revision AND d.step_number<NEW.step_number
          AND d.decision<>'approved')
      OR EXISTS (SELECT 1 FROM hr.travel_approval_step s
        WHERE s.company_id=NEW.company_id AND s.request_id=NEW.request_id
          AND s.revision=NEW.revision AND s.step_number<NEW.step_number
          AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
            WHERE d.company_id=s.company_id AND d.request_id=s.request_id
              AND d.revision=s.revision AND d.step_number=s.step_number
              AND d.decision='approved')) THEN
    RAISE EXCEPTION 'travel decision reviewer/order mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_decision() FROM PUBLIC;
CREATE TRIGGER travel_decision_guard BEFORE INSERT OR UPDATE OR DELETE
  ON hr.travel_approval_decision FOR EACH ROW EXECUTE FUNCTION hr.guard_travel_decision();

CREATE FUNCTION hr.guard_travel_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  request_version integer;
  request_status text;
  request_revision integer;
  revision_kind text;
  submitter uuid;
  creator uuid;
  changed_by uuid;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'travel events are append only' USING ERRCODE='42501';
  END IF;
  SELECT version,status,current_revision,current_revision_kind,submitted_by,
      created_by,last_changed_by
    INTO request_version,request_status,request_revision,revision_kind,submitter,
      creator,changed_by
    FROM hr.travel_request r WHERE r.company_id=NEW.company_id
      AND r.id=NEW.request_id AND r.employee_id=NEW.employee_id;
  IF NOT FOUND OR NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR NEW.version<>request_version THEN
    RAISE EXCEPTION 'travel event actor/version mismatch' USING ERRCODE='P0409';
  END IF;
  IF (NEW.event='request_created' AND (request_version<>1 OR request_status<>'draft'
      OR creator<>NEW.actor_id OR NOT EXISTS (
        SELECT 1 FROM hr.travel_request_revision rev
        WHERE rev.company_id=NEW.company_id AND rev.request_id=NEW.request_id
          AND rev.employee_id=NEW.employee_id AND rev.revision=1
          AND rev.revision_kind='draft' AND rev.created_by=NEW.actor_id
          AND rev.operation_id=NEW.operation_id)))
    OR (NEW.event='request_updated' AND (request_status<>'draft'
      OR changed_by IS DISTINCT FROM NEW.actor_id OR NOT EXISTS (
        SELECT 1 FROM hr.travel_request_revision rev
        WHERE rev.company_id=NEW.company_id AND rev.request_id=NEW.request_id
          AND rev.employee_id=NEW.employee_id AND rev.revision=request_revision
          AND rev.revision_kind='draft' AND rev.created_by=NEW.actor_id
          AND rev.operation_id=NEW.operation_id)))
    OR (NEW.event='request_submitted' AND (request_status<>'pending_approval'
      OR revision_kind<>'submission' OR submitter<>NEW.actor_id OR NOT EXISTS (
        SELECT 1 FROM hr.travel_approval_step s WHERE s.company_id=NEW.company_id
          AND s.request_id=NEW.request_id AND s.revision=request_revision)))
    OR (NEW.event='amendment_submitted' AND (request_status<>'pending_approval'
      OR revision_kind NOT IN ('amendment','cancellation') OR submitter<>NEW.actor_id
      OR NOT EXISTS (SELECT 1 FROM hr.travel_approval_step s
        WHERE s.company_id=NEW.company_id AND s.request_id=NEW.request_id
          AND s.revision=request_revision)))
    OR (NEW.event='approval_approved'
      AND (request_status NOT IN ('pending_approval','approved') OR NOT EXISTS (
        SELECT 1 FROM hr.travel_approval_decision d WHERE d.company_id=NEW.company_id
          AND d.request_id=NEW.request_id AND d.revision=request_revision
          AND d.actor_id=NEW.actor_id AND d.operation_id=NEW.operation_id
          AND d.decision='approved')))
    OR (NEW.event='request_approved' AND (request_status<>'approved'
      OR changed_by IS DISTINCT FROM NEW.actor_id
      OR revision_kind<>'submission' OR NOT EXISTS (
        SELECT 1 FROM hr.travel_approval_step s
        JOIN hr.travel_approval_decision d ON d.company_id=s.company_id
          AND d.request_id=s.request_id AND d.revision=s.revision
          AND d.step_number=s.step_number
        WHERE s.company_id=NEW.company_id AND s.request_id=NEW.request_id
          AND s.revision=request_revision
          AND s.step_number=(SELECT max(last_step.step_number)
            FROM hr.travel_approval_step last_step
            WHERE last_step.company_id=NEW.company_id
              AND last_step.request_id=NEW.request_id
              AND last_step.revision=request_revision)
          AND d.decision='approved' AND d.actor_id=NEW.actor_id
          AND d.operation_id=NEW.operation_id) OR EXISTS (
        SELECT 1 FROM hr.travel_approval_step s WHERE s.company_id=NEW.company_id
          AND s.request_id=NEW.request_id AND s.revision=request_revision
          AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
            WHERE d.company_id=s.company_id AND d.request_id=s.request_id
              AND d.revision=s.revision AND d.step_number=s.step_number
              AND d.decision='approved'))))
    OR (NEW.event='amendment_approved' AND (request_status<>'approved'
      OR changed_by IS DISTINCT FROM NEW.actor_id
      OR revision_kind<>'amendment' OR NOT EXISTS (
        SELECT 1 FROM hr.travel_approval_step s
        JOIN hr.travel_approval_decision d ON d.company_id=s.company_id
          AND d.request_id=s.request_id AND d.revision=s.revision
          AND d.step_number=s.step_number
        WHERE s.company_id=NEW.company_id AND s.request_id=NEW.request_id
          AND s.revision=request_revision
          AND s.step_number=(SELECT max(last_step.step_number)
            FROM hr.travel_approval_step last_step
            WHERE last_step.company_id=NEW.company_id
              AND last_step.request_id=NEW.request_id
              AND last_step.revision=request_revision)
          AND d.decision='approved' AND d.actor_id=NEW.actor_id
          AND d.operation_id=NEW.operation_id) OR EXISTS (
        SELECT 1 FROM hr.travel_approval_step s WHERE s.company_id=NEW.company_id
          AND s.request_id=NEW.request_id AND s.revision=request_revision
          AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
            WHERE d.company_id=s.company_id AND d.request_id=s.request_id
              AND d.revision=s.revision AND d.step_number=s.step_number
              AND d.decision='approved'))))
    OR (NEW.event='request_rejected' AND (request_status<>'rejected'
      OR changed_by IS DISTINCT FROM NEW.actor_id
      OR revision_kind<>'submission' OR NOT EXISTS (
        SELECT 1 FROM hr.travel_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.request_id
          AND d.revision=request_revision
          AND d.actor_id=NEW.actor_id AND d.operation_id=NEW.operation_id
          AND d.decision='rejected')))
    OR (NEW.event='amendment_rejected' AND (request_status<>'approved'
      OR changed_by IS DISTINCT FROM NEW.actor_id
      OR revision_kind NOT IN ('amendment','cancellation') OR NOT EXISTS (
        SELECT 1 FROM hr.travel_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.request_id
          AND d.revision=request_revision
          AND d.actor_id=NEW.actor_id AND d.operation_id=NEW.operation_id
          AND d.decision='rejected')))
    OR (NEW.event='request_cancelled' AND (request_status<>'cancelled'
      OR changed_by<>NEW.actor_id
      OR (revision_kind='cancellation' AND EXISTS (
        SELECT 1 FROM hr.travel_approval_step s WHERE s.company_id=NEW.company_id
          AND s.request_id=NEW.request_id AND s.revision=request_revision
          AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
            WHERE d.company_id=s.company_id AND d.request_id=s.request_id
              AND d.revision=s.revision AND d.step_number=s.step_number
              AND d.decision='approved'))))) THEN
    RAISE EXCEPTION 'travel event does not match request state' USING ERRCODE='P0409';
  END IF;
  NEW.occurred_at:=clock_timestamp();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_event() FROM PUBLIC;
CREATE TRIGGER travel_event_guard BEFORE INSERT OR UPDATE OR DELETE
  ON hr.travel_event FOR EACH ROW EXECUTE FUNCTION hr.guard_travel_event();

CREATE FUNCTION hr.ensure_travel_request_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM hr.travel_event e
    WHERE e.company_id=NEW.company_id AND e.request_id=NEW.id
      AND e.version=NEW.version) THEN
    RAISE EXCEPTION 'travel request change requires event' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.ensure_travel_request_event() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER travel_request_event_presence
  AFTER INSERT OR UPDATE ON hr.travel_request
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
  EXECUTE FUNCTION hr.ensure_travel_request_event();

ALTER TABLE hr.travel_approval_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.travel_policy_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.travel_request ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.travel_request_revision ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.travel_approval_step ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.travel_approval_decision ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.travel_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY travel_policy_read ON hr.travel_approval_policy FOR SELECT
  USING (hr.travel_scope_access(company_id,branch_id,'travel.manage'));
CREATE POLICY travel_policy_create ON hr.travel_approval_policy FOR INSERT
  WITH CHECK (hr.travel_scope_access(company_id,branch_id,'travel.manage')
    AND created_by=hr.actor_id());
CREATE POLICY travel_policy_update ON hr.travel_approval_policy FOR UPDATE
  USING (hr.travel_scope_access(company_id,branch_id,'travel.manage'))
  WITH CHECK (hr.travel_scope_access(company_id,branch_id,'travel.manage'));
CREATE POLICY travel_policy_event_read ON hr.travel_policy_event FOR SELECT USING (
  EXISTS (SELECT 1 FROM hr.travel_approval_policy p WHERE p.company_id=travel_policy_event.company_id
    AND p.id=travel_policy_event.policy_id)
);
CREATE POLICY travel_policy_event_append ON hr.travel_policy_event FOR INSERT WITH CHECK (
  actor_id=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_approval_policy p WHERE p.company_id=travel_policy_event.company_id
      AND p.id=travel_policy_event.policy_id
      AND p.branch_id IS NOT DISTINCT FROM travel_policy_event.branch_id
      AND p.reviewer_user_ids=travel_policy_event.reviewer_user_ids
      AND hr.travel_scope_access(p.company_id,p.branch_id,'travel.manage'))
);

CREATE POLICY travel_request_read ON hr.travel_request FOR SELECT USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND (hr.travel_scope_access(company_id,branch_id,'travel.read')
    OR hr.travel_scope_access(company_id,branch_id,'travel.manage')
    OR hr.travel_scope_access(company_id,branch_id,'travel.review'))
);
CREATE POLICY travel_request_create ON hr.travel_request FOR INSERT WITH CHECK (
  created_by=hr.actor_id() AND submitted_by IS NULL
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND hr.travel_scope_access(company_id,branch_id,'travel.manage')
);
CREATE POLICY travel_request_update ON hr.travel_request FOR UPDATE
  USING (hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND (hr.travel_scope_access(company_id,branch_id,'travel.manage')
      OR hr.travel_scope_access(company_id,branch_id,'travel.review')))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND (hr.travel_scope_access(company_id,branch_id,'travel.manage')
      OR hr.travel_scope_access(company_id,branch_id,'travel.review')));

CREATE POLICY travel_revision_read ON hr.travel_request_revision FOR SELECT USING (
  EXISTS (SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_request_revision.company_id
    AND r.id=travel_request_revision.request_id AND r.employee_id=travel_request_revision.employee_id)
);
CREATE POLICY travel_revision_append ON hr.travel_request_revision FOR INSERT WITH CHECK (
  created_by=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_request_revision.company_id
      AND r.id=travel_request_revision.request_id AND r.employee_id=travel_request_revision.employee_id
      AND hr.travel_scope_access(r.company_id,r.branch_id,'travel.manage'))
);
CREATE POLICY travel_step_read ON hr.travel_approval_step FOR SELECT USING (
  EXISTS (SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_approval_step.company_id
    AND r.id=travel_approval_step.request_id AND r.employee_id=travel_approval_step.employee_id)
);
CREATE POLICY travel_step_append ON hr.travel_approval_step FOR INSERT WITH CHECK (
  created_by=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_approval_step.company_id
      AND r.id=travel_approval_step.request_id AND r.employee_id=travel_approval_step.employee_id
      AND hr.travel_scope_access(r.company_id,r.branch_id,'travel.manage'))
);
CREATE POLICY travel_decision_read ON hr.travel_approval_decision FOR SELECT USING (
  EXISTS (SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_approval_decision.company_id
    AND r.id=travel_approval_decision.request_id AND r.employee_id=travel_approval_decision.employee_id)
);
CREATE POLICY travel_decision_append ON hr.travel_approval_decision FOR INSERT WITH CHECK (
  actor_id=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_approval_decision.company_id
      AND r.id=travel_approval_decision.request_id AND r.employee_id=travel_approval_decision.employee_id
      AND hr.employee_has_access(r.company_id,r.employee_id,'employee.read_sensitive')
      AND hr.travel_scope_access(r.company_id,r.branch_id,'travel.review'))
);
CREATE POLICY travel_event_read ON hr.travel_event FOR SELECT USING (
  EXISTS (SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_event.company_id
    AND r.id=travel_event.request_id AND r.employee_id=travel_event.employee_id)
);
CREATE POLICY travel_event_append ON hr.travel_event FOR INSERT WITH CHECK (
  actor_id=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_event.company_id
      AND r.id=travel_event.request_id AND r.employee_id=travel_event.employee_id
      AND hr.employee_has_access(r.company_id,r.employee_id,'employee.read_sensitive')
      AND (hr.travel_scope_access(r.company_id,r.branch_id,'travel.manage')
        OR hr.travel_scope_access(r.company_id,r.branch_id,'travel.review')))
);

CREATE TRIGGER travel_policy_no_delete BEFORE DELETE ON hr.travel_approval_policy
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();
CREATE TRIGGER travel_policy_event_immutable BEFORE UPDATE OR DELETE ON hr.travel_policy_event
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();
CREATE TRIGGER travel_revision_immutable BEFORE UPDATE OR DELETE ON hr.travel_request_revision
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();
CREATE TRIGGER travel_step_immutable BEFORE UPDATE OR DELETE ON hr.travel_approval_step
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();
CREATE TRIGGER travel_decision_immutable BEFORE UPDATE OR DELETE ON hr.travel_approval_decision
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();
CREATE TRIGGER travel_event_immutable BEFORE UPDATE OR DELETE ON hr.travel_event
  FOR EACH ROW EXECUTE FUNCTION hr.reject_expense_claim_history_mutation();

