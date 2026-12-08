-- F09 requisition requests, approval workflow, and final-approval seat reservations.
-- Requires F08 migration 148 (hr.staffing_plan_line).
CREATE TABLE hr.recruitment_approval_policy (
  company_id uuid PRIMARY KEY REFERENCES hr.company(id),
  version integer NOT NULL CHECK (version>0),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE hr.recruitment_approval_level (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  stage_key text NOT NULL CHECK (stage_key ~ '^[a-z][a-z0-9_]{1,39}$'
    AND stage_key NOT IN ('hr','senior')),
  position smallint NOT NULL CHECK (position BETWEEN 2 AND 31),
  permission text NOT NULL CHECK (permission ~ '^recruitment[.]approve[.]inserted[.][a-z][a-z0-9_]{1,39}$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,stage_key),
  UNIQUE(company_id,position),
  UNIQUE(company_id,permission),
  FOREIGN KEY(company_id) REFERENCES hr.company(id),
  CHECK (permission='recruitment.approve.inserted.'||stage_key)
);

CREATE TABLE hr.recruitment_approval_policy_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  version integer NOT NULL CHECK (version>0),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  inserted_levels jsonb NOT NULL CHECK (jsonb_typeof(inserted_levels)='array'),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,version),
  FOREIGN KEY(company_id) REFERENCES hr.company(id)
);

CREATE TABLE hr.recruitment_request (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  department_id uuid NOT NULL,
  staffing_plan_line_id uuid NOT NULL,
  branch_id uuid,
  job_title_id uuid,
  requested_headcount integer NOT NULL CHECK (requested_headcount>0),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 2000),
  budget_amount numeric,
  budget_currency text,
  headcount_exception_requested boolean NOT NULL DEFAULT false,
  headcount_exception_reason text,
  budget_exception_requested boolean NOT NULL DEFAULT false,
  budget_exception_reason text,
  headcount_exception_approved boolean NOT NULL DEFAULT false,
  budget_exception_approved boolean NOT NULL DEFAULT false,
  status text NOT NULL CHECK (status IN (
    'draft','pending_approval','approved','rejected','cancelled','closed'
  )),
  version integer NOT NULL CHECK (version>0),
  last_change_kind text NOT NULL CHECK (last_change_kind IN (
    'create','edit','submit','approval','reject','cancel','close'
  )),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_operation uuid NOT NULL,
  last_operation uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,id,version),
  FOREIGN KEY(company_id,department_id) REFERENCES hr.organization_unit(company_id,id),
  FOREIGN KEY(company_id,staffing_plan_line_id)
    REFERENCES hr.staffing_plan_line(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,job_title_id) REFERENCES hr.job_title(company_id,id),
  CHECK ((budget_amount IS NULL)=(budget_currency IS NULL)),
  CHECK (budget_amount IS NULL OR budget_amount>=0),
  CHECK (budget_currency IS NULL OR budget_currency IN ('USD','LBP')),
  CHECK ((headcount_exception_requested AND
      length(btrim(coalesce(headcount_exception_reason,''))) BETWEEN 1 AND 2000)
    OR (NOT headcount_exception_requested AND headcount_exception_reason IS NULL)),
  CHECK ((budget_exception_requested AND
      length(btrim(coalesce(budget_exception_reason,''))) BETWEEN 1 AND 2000)
    OR (NOT budget_exception_requested AND budget_exception_reason IS NULL)),
  CHECK (NOT headcount_exception_approved OR headcount_exception_requested),
  CHECK (NOT budget_exception_approved OR budget_exception_requested),
  CHECK (status IN ('approved','closed','cancelled') OR
    (NOT headcount_exception_approved AND NOT budget_exception_approved))
);
CREATE INDEX recruitment_request_scope_status_idx
  ON hr.recruitment_request(company_id,branch_id,status,created_at DESC,id);
CREATE INDEX recruitment_request_department_idx
  ON hr.recruitment_request(company_id,department_id,created_at DESC,id);

-- One aggregate reservation per approved request; the per-seat identity is the
-- derived composite (reservation_id,seat_ordinal). Downstream records reuse it.
CREATE TABLE hr.recruitment_headcount_reservation (
  reservation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  staffing_plan_line_id uuid NOT NULL,
  approved_quantity integer NOT NULL CHECK (approved_quantity>0),
  occupied_quantity integer NOT NULL DEFAULT 0 CHECK (occupied_quantity>=0),
  released_quantity integer NOT NULL DEFAULT 0 CHECK (released_quantity>=0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,reservation_id),
  UNIQUE(company_id,request_id),
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.recruitment_request(company_id,id),
  FOREIGN KEY(company_id,staffing_plan_line_id)
    REFERENCES hr.staffing_plan_line(company_id,id),
  CHECK (occupied_quantity+released_quantity<=approved_quantity)
);
CREATE INDEX recruitment_headcount_active_line_idx
  ON hr.recruitment_headcount_reservation(company_id,staffing_plan_line_id)
  WHERE approved_quantity>released_quantity;

CREATE FUNCTION hr.guard_recruitment_headcount_reservation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_headcount_reservation$
DECLARE request_row hr.recruitment_request%ROWTYPE;
BEGIN
  SELECT * INTO request_row FROM hr.recruitment_request
  WHERE company_id=NEW.company_id AND id=NEW.request_id;
  IF NOT FOUND OR request_row.staffing_plan_line_id<>NEW.staffing_plan_line_id THEN
    RAISE EXCEPTION 'reservation must reference its request staffing-plan line'
      USING ERRCODE='P0409';
  END IF;
  IF TG_OP='INSERT' THEN
    IF request_row.status<>'approved'
        OR request_row.last_change_kind<>'approval'
        OR request_row.last_changed_by<>hr.actor_id()
        OR request_row.last_operation<>
          NULLIF(current_setting('hr.operation_id',true),'')::uuid
        OR NEW.approved_quantity<>request_row.requested_headcount
        OR NEW.occupied_quantity<>0 OR NEW.released_quantity<>0 THEN
      RAISE EXCEPTION 'reservation is created once with final approval quantity'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.reservation_id IS DISTINCT FROM OLD.reservation_id
        OR NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.request_id IS DISTINCT FROM OLD.request_id
        OR NEW.staffing_plan_line_id IS DISTINCT FROM OLD.staffing_plan_line_id
        OR NEW.approved_quantity IS DISTINCT FROM OLD.approved_quantity
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
        OR NEW.occupied_quantity IS DISTINCT FROM OLD.occupied_quantity
        OR NEW.released_quantity<OLD.released_quantity THEN
      RAISE EXCEPTION 'reservation identity and approved quantity are immutable'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.released_quantity IS DISTINCT FROM OLD.released_quantity
        AND (request_row.status<>'cancelled'
          OR request_row.last_change_kind<>'cancel'
          OR request_row.last_changed_by<>hr.actor_id()
          OR request_row.last_operation<>
            NULLIF(current_setting('hr.operation_id',true),'')::uuid
          OR NEW.released_quantity<>
            NEW.approved_quantity-NEW.occupied_quantity) THEN
      RAISE EXCEPTION 'cancellation releases only unoccupied approved quantity'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  NEW.updated_at:=now();
  RETURN NEW;
END
$guard_recruitment_headcount_reservation$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_headcount_reservation() FROM PUBLIC;
CREATE TRIGGER recruitment_headcount_reservation_guard
  BEFORE INSERT OR UPDATE ON hr.recruitment_headcount_reservation
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_headcount_reservation();


CREATE TABLE hr.recruitment_approval_step (
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  step_number smallint NOT NULL CHECK (step_number BETWEEN 1 AND 32),
  stage_key text NOT NULL CHECK (stage_key ~ '^[a-z][a-z0-9_]{1,39}$'),
  permission text NOT NULL CHECK (permission IN (
    'recruitment.approve.hr','recruitment.approve.senior'
  ) OR permission ~ '^recruitment[.]approve[.]inserted[.][a-z][a-z0-9_]{1,39}$'),
  decision text CHECK (decision IN ('approved','rejected')),
  reason text CHECK (reason IS NULL OR length(btrim(reason)) BETWEEN 1 AND 2000),
  actor_id uuid REFERENCES hr.app_user(id),
  operation_id uuid,
  decided_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,request_id,step_number),
  UNIQUE(company_id,request_id,stage_key),
  FOREIGN KEY(company_id,request_id) REFERENCES hr.recruitment_request(company_id,id),
  CHECK ((decision IS NULL AND reason IS NULL AND actor_id IS NULL
      AND operation_id IS NULL AND decided_at IS NULL)
    OR (decision IS NOT NULL AND actor_id IS NOT NULL
      AND operation_id IS NOT NULL AND decided_at IS NOT NULL
      AND (decision<>'rejected' OR length(btrim(coalesce(reason,''))) BETWEEN 1 AND 2000))),
  CHECK ((stage_key='hr' AND step_number=1
      AND permission='recruitment.approve.hr')
    OR (stage_key='senior' AND step_number=32
      AND permission='recruitment.approve.senior')
    OR (stage_key NOT IN ('hr','senior')
      AND step_number BETWEEN 2 AND 31
      AND permission='recruitment.approve.inserted.'||stage_key))
);
CREATE INDEX recruitment_approval_pending_idx
  ON hr.recruitment_approval_step(company_id,request_id,step_number)
  WHERE decision IS NULL;

CREATE TABLE hr.recruitment_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  version integer NOT NULL CHECK (version>0),
  event_type text NOT NULL CHECK (event_type IN (
    'request_created','request_updated','request_submitted','approval_approved',
    'request_approved','request_rejected','request_cancelled','request_closed',
    'headcount_exception_approved','budget_exception_approved',
    'headcount_reserved','headcount_reservation_released'
  )),
  from_status text CHECK (from_status IS NULL OR from_status IN (
    'draft','pending_approval','approved','rejected','cancelled','closed'
  )),
  to_status text NOT NULL CHECK (to_status IN (
    'draft','pending_approval','approved','rejected','cancelled','closed'
  )),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  details jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(details)='object'),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,request_id,version,event_type),
  FOREIGN KEY(company_id,request_id) REFERENCES hr.recruitment_request(company_id,id)
);
CREATE INDEX recruitment_event_timeline_idx
  ON hr.recruitment_event(company_id,request_id,version DESC,id);

CREATE FUNCTION hr.recruitment_any_approver_access(
  p_company uuid,p_branch uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_any_approver_access$
  SELECT
    CASE WHEN p_branch IS NULL THEN
      hr.can_access(p_company,'recruitment.approve.hr')
      OR hr.can_access(p_company,'recruitment.approve.senior')
      OR EXISTS (SELECT 1 FROM hr.permission_grant g
        WHERE g.company_id=p_company AND g.user_id=hr.actor_id()
          AND g.permission ~ '^recruitment[.]approve[.]inserted[.]')
      OR EXISTS (SELECT 1 FROM hr.user_company_role u
        JOIN hr.role_permission rp USING(company_id,role_code)
        WHERE u.company_id=p_company AND u.user_id=hr.actor_id()
          AND rp.permission ~ '^recruitment[.]approve[.]inserted[.]')
    ELSE
      hr.can_access_branch(p_company,p_branch,'recruitment.approve.hr')
      OR hr.can_access_branch(p_company,p_branch,'recruitment.approve.senior')
      OR EXISTS (SELECT 1 FROM hr.permission_grant g
        WHERE g.company_id=p_company AND g.user_id=hr.actor_id()
          AND g.permission ~ '^recruitment[.]approve[.]inserted[.]')
      OR EXISTS (SELECT 1 FROM hr.user_company_role u
        JOIN hr.role_permission rp USING(company_id,role_code)
        WHERE u.company_id=p_company AND u.user_id=hr.actor_id()
          AND rp.permission ~ '^recruitment[.]approve[.]inserted[.]')
      OR EXISTS (SELECT 1 FROM hr.user_branch_role u
        JOIN hr.role_permission rp USING(company_id,role_code)
        WHERE u.company_id=p_company AND u.branch_id=p_branch
          AND u.user_id=hr.actor_id()
          AND rp.permission ~ '^recruitment[.]approve[.]inserted[.]')
    END
$recruitment_any_approver_access$;
REVOKE ALL ON FUNCTION hr.recruitment_any_approver_access(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_scope_access(
  p_company uuid,p_branch uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (
      SELECT 1 FROM hr.app_user u JOIN hr.membership m
        ON m.user_id=u.id AND m.company_id=p_company
      JOIN hr.company c ON c.id=p_company AND c.archived_at IS NULL
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL
    )
    AND (p_permission IN (
      'recruitment.request.read','recruitment.request.manage',
      'recruitment.approve.hr','recruitment.approve.senior',
      'recruitment_request.budget_exception.approve',
      'recruitment.approval_policy.manage'
    ) OR p_permission ~ '^recruitment[.]approve[.]inserted[.][a-z][a-z0-9_]{1,39}$')
    AND CASE
      WHEN p_permission='recruitment.approval_policy.manage'
        THEN p_branch IS NULL AND hr.can_access(p_company,p_permission)
      WHEN p_branch IS NULL THEN
        hr.can_access(p_company,p_permission)
        OR (p_permission='recruitment.request.read'
          AND (hr.can_access(p_company,'recruitment.request.manage')
            OR hr.recruitment_any_approver_access(p_company,NULL)))
      ELSE
        hr.can_access_branch(p_company,p_branch,p_permission)
        OR (p_permission='recruitment.request.read'
          AND (hr.can_access_branch(p_company,p_branch,'recruitment.request.manage')
            OR hr.recruitment_any_approver_access(p_company,p_branch)))
    END
$$;
REVOKE ALL ON FUNCTION hr.recruitment_scope_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_request_has_access(
  p_company uuid,p_request uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT COALESCE((
    SELECT hr.recruitment_scope_access(r.company_id,r.branch_id,p_permission)
    FROM hr.recruitment_request r
    WHERE r.company_id=p_company AND r.id=p_request
  ),false)
$$;
REVOKE ALL ON FUNCTION hr.recruitment_request_has_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_department_branch(
  p_company uuid,p_department uuid
) RETURNS TABLE(branch_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT u.branch_id
  FROM hr.organization_unit u
  WHERE u.company_id=p_company AND u.id=p_department
    AND u.kind='department' AND u.archived_at IS NULL
    AND (u.branch_id IS NULL
      AND hr.recruitment_scope_access(p_company,NULL,'recruitment.request.manage')
      OR u.branch_id IS NOT NULL
      AND hr.recruitment_scope_access(p_company,u.branch_id,'recruitment.request.manage'))
$$;
REVOKE ALL ON FUNCTION hr.recruitment_department_branch(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_job_title_is_active(
  p_company uuid,p_title uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_job_title_is_active$
  SELECT EXISTS (SELECT 1 FROM hr.job_title t
    WHERE t.company_id=p_company AND t.id=p_title AND t.archived_at IS NULL)
$recruitment_job_title_is_active$;
REVOKE ALL ON FUNCTION hr.recruitment_job_title_is_active(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_request_branch_scope(
  p_company uuid,p_request uuid,p_permission text
) RETURNS TABLE(branch_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT r.branch_id FROM hr.recruitment_request r
  WHERE r.company_id=p_company AND r.id=p_request
    AND hr.recruitment_scope_access(r.company_id,r.branch_id,p_permission)
$$;
REVOKE ALL ON FUNCTION hr.recruitment_request_branch_scope(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.guard_recruitment_request_update()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.id IS DISTINCT FROM OLD.id
      OR NEW.created_by IS DISTINCT FROM OLD.created_by
      OR NEW.created_operation IS DISTINCT FROM OLD.created_operation
      OR NEW.created_at IS DISTINCT FROM OLD.created_at
      OR NEW.department_id IS DISTINCT FROM OLD.department_id
      OR NEW.staffing_plan_line_id IS DISTINCT FROM OLD.staffing_plan_line_id
      OR NEW.branch_id IS DISTINCT FROM OLD.branch_id THEN
    RAISE EXCEPTION 'recruitment request identity and scope are immutable'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.version<>OLD.version+1 OR NEW.last_changed_by IS DISTINCT FROM hr.actor_id()
      OR NEW.last_operation IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR NEW.updated_at<OLD.updated_at THEN
    RAISE EXCEPTION 'recruitment request change metadata is invalid'
      USING ERRCODE='P0409';
  END IF;
  IF OLD.status='draft' AND NEW.status='draft' THEN
    IF NEW.last_change_kind<>'edit'
        OR NEW.status IS DISTINCT FROM OLD.status
        OR NEW.headcount_exception_approved IS DISTINCT FROM OLD.headcount_exception_approved
        OR NEW.budget_exception_approved IS DISTINCT FROM OLD.budget_exception_approved THEN
      RAISE EXCEPTION 'invalid draft edit'
        USING ERRCODE='P0409';
    END IF;
  ELSIF OLD.status='draft' AND NEW.status='pending_approval' THEN
    IF NEW.last_change_kind<>'submit'
        OR NOT EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
          WHERE s.company_id=NEW.company_id AND s.request_id=NEW.id
            AND s.stage_key='hr' AND s.step_number=1
            AND s.permission='recruitment.approve.hr')
        OR NOT EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
          WHERE s.company_id=NEW.company_id AND s.request_id=NEW.id
            AND s.stage_key='senior' AND s.step_number=32
            AND s.permission='recruitment.approve.senior')
        OR (to_jsonb(NEW)-'status'-'version'-'last_change_kind'-'last_changed_by'-'last_operation'-'updated_at')
          IS DISTINCT FROM
           (to_jsonb(OLD)-'status'-'version'-'last_change_kind'-'last_changed_by'-'last_operation'-'updated_at') THEN
      RAISE EXCEPTION 'invalid request submission'
        USING ERRCODE='P0409';
    END IF;
  ELSIF OLD.status='pending_approval'
      AND NEW.status IN ('pending_approval','approved','rejected') THEN
    IF NEW.last_change_kind NOT IN ('approval','reject')
        OR NEW.department_id IS DISTINCT FROM OLD.department_id
        OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
        OR NEW.job_title_id IS DISTINCT FROM OLD.job_title_id
        OR NEW.requested_headcount IS DISTINCT FROM OLD.requested_headcount
        OR NEW.reason IS DISTINCT FROM OLD.reason
        OR NEW.budget_amount IS DISTINCT FROM OLD.budget_amount
        OR NEW.budget_currency IS DISTINCT FROM OLD.budget_currency
        OR NEW.headcount_exception_requested IS DISTINCT FROM OLD.headcount_exception_requested
        OR NEW.headcount_exception_reason IS DISTINCT FROM OLD.headcount_exception_reason
        OR NEW.budget_exception_requested IS DISTINCT FROM OLD.budget_exception_requested
        OR NEW.budget_exception_reason IS DISTINCT FROM OLD.budget_exception_reason THEN
      RAISE EXCEPTION 'invalid approval transition'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.last_change_kind='approval' AND NOT EXISTS (
        SELECT 1 FROM hr.recruitment_approval_step s
        WHERE s.company_id=NEW.company_id AND s.request_id=NEW.id
          AND s.decision='approved' AND s.actor_id=hr.actor_id()
          AND s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
      ) THEN
      RAISE EXCEPTION 'approval transition lacks its approval decision'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.last_change_kind='reject' AND NOT EXISTS (
        SELECT 1 FROM hr.recruitment_approval_step s
        WHERE s.company_id=NEW.company_id AND s.request_id=NEW.id
          AND s.decision='rejected' AND s.actor_id=hr.actor_id()
          AND s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
          AND length(btrim(coalesce(s.reason,'')))>0
      ) THEN
      RAISE EXCEPTION 'rejection transition lacks its rejection decision'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.headcount_exception_approved IS DISTINCT FROM OLD.headcount_exception_approved
        AND (NOT NEW.headcount_exception_approved
          OR NOT NEW.headcount_exception_requested
          OR NOT EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
            WHERE s.company_id=NEW.company_id AND s.request_id=NEW.id
              AND s.stage_key='senior' AND s.decision='approved'
              AND s.actor_id=hr.actor_id()
              AND s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
              AND length(btrim(coalesce(s.reason,'')))>0)) THEN
      RAISE EXCEPTION 'headcount exception requires explicit senior approval'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.budget_exception_approved IS DISTINCT FROM OLD.budget_exception_approved
        AND (NOT NEW.budget_exception_approved
          OR NOT NEW.budget_exception_requested
          OR NOT hr.recruitment_scope_access(
            NEW.company_id,NEW.branch_id,'recruitment_request.budget_exception.approve')
          OR NOT EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
            WHERE s.company_id=NEW.company_id AND s.request_id=NEW.id
              AND s.stage_key='senior' AND s.decision='approved'
              AND s.actor_id=hr.actor_id()
              AND s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
              AND length(btrim(coalesce(s.reason,'')))>0)) THEN
      RAISE EXCEPTION 'budget exception requires explicit special approval'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.status='approved' AND (
        NOT EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
          WHERE s.company_id=NEW.company_id AND s.request_id=NEW.id
            AND s.stage_key='hr' AND s.decision='approved')
        OR NOT EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
          WHERE s.company_id=NEW.company_id AND s.request_id=NEW.id
            AND s.stage_key='senior' AND s.decision='approved')
        OR EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
          WHERE s.company_id=NEW.company_id AND s.request_id=NEW.id
            AND s.decision IS NULL)
        OR (NEW.headcount_exception_requested AND NOT NEW.headcount_exception_approved)
        OR (NEW.budget_exception_requested AND NOT NEW.budget_exception_approved)) THEN
      RAISE EXCEPTION 'request cannot be approved before required stages and exceptions'
        USING ERRCODE='P0409';
    END IF;
  ELSIF OLD.status='approved' AND NEW.status IN ('cancelled','closed') THEN
    IF (NEW.status='cancelled' AND NEW.last_change_kind<>'cancel')
        OR (NEW.status='closed' AND NEW.last_change_kind<>'close')
        OR (to_jsonb(NEW)-'status'-'version'-'last_change_kind'-'last_changed_by'-'last_operation'-'updated_at')
          IS DISTINCT FROM
           (to_jsonb(OLD)-'status'-'version'-'last_change_kind'-'last_changed_by'-'last_operation'-'updated_at') THEN
      RAISE EXCEPTION 'invalid vacancy transition'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    RAISE EXCEPTION 'invalid recruitment request transition'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_request_update() FROM PUBLIC;
CREATE FUNCTION hr.recruitment_staffing_plan_line_department(
  p_company uuid,p_line uuid
) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_staffing_plan_line_department$
  SELECT l.department_id
  FROM hr.staffing_plan_line l
  JOIN hr.staffing_plan p
    ON p.company_id=l.company_id AND p.id=l.plan_id
  WHERE l.company_id=p_company AND l.id=p_line
    AND p.status='draft' AND p.archived_at IS NULL
$recruitment_staffing_plan_line_department$;
REVOKE ALL ON FUNCTION hr.recruitment_staffing_plan_line_department(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.lock_recruitment_staffing_plan_line(
  p_company uuid,p_request uuid
) RETURNS TABLE(planned_headcount integer)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $lock_recruitment_staffing_plan_line$
DECLARE line_headcount integer;
BEGIN
  SELECT l.planned_headcount INTO line_headcount
  FROM hr.recruitment_request r
  JOIN hr.staffing_plan_line l
    ON l.company_id=r.company_id AND l.id=r.staffing_plan_line_id
  JOIN hr.staffing_plan p
    ON p.company_id=l.company_id AND p.id=l.plan_id
  WHERE r.company_id=p_company AND r.id=p_request
    AND p.status='draft' AND p.archived_at IS NULL
    AND (hr.recruitment_request_has_access(
      r.company_id,r.id,'recruitment.request.manage')
      OR hr.recruitment_any_approver_access(r.company_id,r.branch_id))
  FOR UPDATE OF l,p;
  IF NOT FOUND THEN RETURN; END IF;
  RETURN QUERY SELECT line_headcount;
END
$lock_recruitment_staffing_plan_line$;
REVOKE ALL ON FUNCTION hr.lock_recruitment_staffing_plan_line(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_staffing_line_display(
  p_company uuid,p_request uuid
) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_staffing_line_display$
  SELECT CASE WHEN hr.recruitment_request_has_access(
      r.company_id,r.id,'recruitment.request.read')
    THEN jsonb_build_object(
      'id',l.id,'staffing_plan_id',p.id,'department_id',l.department_id,
      'job_title_id',l.job_title_id,'planned_headcount',l.planned_headcount,
      'budget_amount',l.budget_amount,'budget_currency',l.budget_currency,
      'period_start',p.period_start,'period_end',p.period_end,'status',p.status)
    ELSE NULL END
  FROM hr.recruitment_request r
  JOIN hr.staffing_plan_line l
    ON l.company_id=r.company_id AND l.id=r.staffing_plan_line_id
  JOIN hr.staffing_plan p
    ON p.company_id=l.company_id AND p.id=l.plan_id
  WHERE r.company_id=p_company AND r.id=p_request
$recruitment_staffing_line_display$;
REVOKE ALL ON FUNCTION hr.recruitment_staffing_line_display(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.guard_recruitment_request_insert()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_request_insert$
DECLARE line_department uuid;
BEGIN
  SELECT l.department_id INTO line_department
  FROM hr.staffing_plan_line l
  JOIN hr.staffing_plan p
    ON p.company_id=l.company_id AND p.id=l.plan_id
  WHERE l.company_id=NEW.company_id AND l.id=NEW.staffing_plan_line_id
    AND p.status='draft' AND p.archived_at IS NULL;
  IF NOT FOUND OR line_department IS DISTINCT FROM NEW.department_id THEN
    RAISE EXCEPTION 'request department must match its staffing-plan line'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$guard_recruitment_request_insert$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_request_insert() FROM PUBLIC;
CREATE TRIGGER recruitment_request_insert_guard
  BEFORE INSERT ON hr.recruitment_request
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_request_insert();

CREATE TRIGGER recruitment_request_update_guard
  BEFORE UPDATE ON hr.recruitment_request
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_request_update();

CREATE FUNCTION hr.guard_recruitment_approval_stage_insert()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (
      SELECT 1 FROM hr.recruitment_request r
      WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id
        AND r.status='draft'
        AND hr.recruitment_request_has_access(
          r.company_id,r.id,'recruitment.request.manage')
    ) OR NULLIF(current_setting('hr.operation_id',true),'') IS NULL THEN
    RAISE EXCEPTION 'approval stages are only snapshotted at submission'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_approval_stage_insert() FROM PUBLIC;
CREATE TRIGGER recruitment_approval_stage_insert
  BEFORE INSERT ON hr.recruitment_approval_step
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_approval_stage_insert();

CREATE FUNCTION hr.guard_recruitment_approval_decision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'recruitment approval decisions are immutable'
      USING ERRCODE='P0409';
  END IF;
  IF NOT EXISTS (
      SELECT 1 FROM hr.recruitment_request r
      WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id
        AND r.status='pending_approval' AND r.created_by<>hr.actor_id()
    ) OR EXISTS (
      SELECT 1 FROM hr.recruitment_approval_step prior
      WHERE prior.company_id=NEW.company_id AND prior.request_id=NEW.request_id
        AND prior.step_number<NEW.step_number AND prior.decision IS NULL
    ) THEN
    RAISE EXCEPTION 'approval step is not current or self approval is forbidden'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.request_id IS DISTINCT FROM OLD.request_id
      OR NEW.step_number IS DISTINCT FROM OLD.step_number
      OR NEW.stage_key IS DISTINCT FROM OLD.stage_key
      OR NEW.permission IS DISTINCT FROM OLD.permission
      OR OLD.decision IS NOT NULL
      OR NEW.decision IS NULL
      OR NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'invalid recruitment approval decision'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_approval_decision() FROM PUBLIC;
CREATE TRIGGER recruitment_approval_decision_guard
  BEFORE UPDATE OR DELETE ON hr.recruitment_approval_step
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_approval_decision();

CREATE FUNCTION hr.guard_recruitment_event_append_only()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'recruitment audit events are append only'
    USING ERRCODE='P0409';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_event_append_only() FROM PUBLIC;
CREATE TRIGGER recruitment_event_append_only
  BEFORE UPDATE OR DELETE ON hr.recruitment_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_event_append_only();
CREATE TRIGGER recruitment_policy_event_append_only
  BEFORE UPDATE OR DELETE ON hr.recruitment_approval_policy_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_event_append_only();

CREATE FUNCTION hr.guard_recruitment_event_presence()
RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog,hr AS $guard_recruitment_event_presence$
DECLARE required_event text;
BEGIN
  required_event:=CASE NEW.last_change_kind
    WHEN 'create' THEN 'request_created'
    WHEN 'edit' THEN 'request_updated'
    WHEN 'submit' THEN 'request_submitted'
    WHEN 'approval' THEN 'approval_approved'
    WHEN 'reject' THEN 'request_rejected'
    WHEN 'cancel' THEN 'request_cancelled'
    WHEN 'close' THEN 'request_closed'
    ELSE NULL
  END;
  IF required_event IS NULL OR NOT EXISTS (
    SELECT 1 FROM hr.recruitment_event e
    WHERE e.company_id=NEW.company_id AND e.request_id=NEW.id
      AND e.version=NEW.version AND e.event_type=required_event
      AND e.actor_id=NEW.last_changed_by AND e.operation_id=NEW.last_operation
      AND e.to_status=NEW.status
  ) THEN
    RAISE EXCEPTION 'recruitment request version lacks audit event'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.status='approved' AND NOT EXISTS (
    SELECT 1 FROM hr.recruitment_event e
    WHERE e.company_id=NEW.company_id AND e.request_id=NEW.id
      AND e.version=NEW.version AND e.event_type='request_approved'
      AND e.actor_id=NEW.last_changed_by AND e.operation_id=NEW.last_operation
      AND e.to_status='approved'
  ) THEN
    RAISE EXCEPTION 'approved request lacks final audit event'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.status='approved' AND NOT EXISTS (
    SELECT 1 FROM hr.recruitment_event e
    WHERE e.company_id=NEW.company_id AND e.request_id=NEW.id
      AND e.version=NEW.version AND e.event_type='headcount_reserved'
      AND e.actor_id=NEW.last_changed_by AND e.operation_id=NEW.last_operation
      AND e.to_status='approved'
  ) THEN
    RAISE EXCEPTION 'approved request lacks its reservation audit event'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.status='approved' AND (
    SELECT count(*) FROM hr.recruitment_headcount_reservation r
    WHERE r.company_id=NEW.company_id AND r.request_id=NEW.id
      AND r.staffing_plan_line_id=NEW.staffing_plan_line_id
      AND r.approved_quantity=NEW.requested_headcount
  )<>1 THEN
    RAISE EXCEPTION 'approved request must have one matching quantity reservation'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.status IN ('cancelled','closed') AND EXISTS (
    SELECT 1 FROM hr.recruitment_headcount_reservation r
    WHERE r.company_id=NEW.company_id AND r.request_id=NEW.id
      AND r.released_quantity>0
  ) AND NOT EXISTS (
    SELECT 1 FROM hr.recruitment_event e
    WHERE e.company_id=NEW.company_id AND e.request_id=NEW.id
      AND e.version=NEW.version AND e.event_type='headcount_reservation_released'
      AND e.actor_id=NEW.last_changed_by AND e.operation_id=NEW.last_operation
      AND e.to_status=NEW.status
  ) THEN
    RAISE EXCEPTION 'released reservations lack an audit event'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.status='closed' AND EXISTS (
    SELECT 1 FROM hr.recruitment_headcount_reservation r
    WHERE r.company_id=NEW.company_id AND r.request_id=NEW.id
      AND r.released_quantity<>r.approved_quantity-r.occupied_quantity
  ) THEN
    RAISE EXCEPTION 'closed requests must release every unoccupied reserved seat'
      USING ERRCODE='P0409';
  END IF;
  IF TG_OP='UPDATE' AND NEW.last_change_kind='approval'
      AND NEW.headcount_exception_approved IS DISTINCT FROM OLD.headcount_exception_approved
      AND NOT EXISTS (
        SELECT 1 FROM hr.recruitment_event e
        WHERE e.company_id=NEW.company_id AND e.request_id=NEW.id
          AND e.version=NEW.version AND e.event_type='headcount_exception_approved'
          AND e.actor_id=NEW.last_changed_by AND e.operation_id=NEW.last_operation
          AND e.to_status=NEW.status
      ) THEN
    RAISE EXCEPTION 'headcount exception lacks audit event'
      USING ERRCODE='P0409';
  END IF;
  IF TG_OP='UPDATE' AND NEW.last_change_kind='approval'
      AND NEW.budget_exception_approved IS DISTINCT FROM OLD.budget_exception_approved
      AND NOT EXISTS (
        SELECT 1 FROM hr.recruitment_event e
        WHERE e.company_id=NEW.company_id AND e.request_id=NEW.id
          AND e.version=NEW.version AND e.event_type='budget_exception_approved'
          AND e.actor_id=NEW.last_changed_by AND e.operation_id=NEW.last_operation
          AND e.to_status=NEW.status
      ) THEN
    RAISE EXCEPTION 'budget exception lacks audit event'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$guard_recruitment_event_presence$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_event_presence() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER recruitment_request_event_presence
  AFTER INSERT OR UPDATE ON hr.recruitment_request
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_event_presence();

ALTER TABLE hr.recruitment_approval_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_approval_level ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_approval_policy_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_request ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_headcount_reservation ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_approval_step ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY recruitment_policy_read ON hr.recruitment_approval_policy
  FOR SELECT USING (EXISTS (
    SELECT 1 FROM hr.membership m JOIN hr.app_user u ON u.id=m.user_id
    WHERE m.company_id=recruitment_approval_policy.company_id
      AND m.user_id=hr.actor_id() AND u.disabled_at IS NULL));
CREATE POLICY recruitment_policy_manage ON hr.recruitment_approval_policy
  FOR INSERT WITH CHECK (updated_by=hr.actor_id()
    AND hr.recruitment_scope_access(company_id,NULL,'recruitment.approval_policy.manage'));
CREATE POLICY recruitment_policy_update ON hr.recruitment_approval_policy
  FOR UPDATE USING (hr.recruitment_scope_access(company_id,NULL,'recruitment.approval_policy.manage'))
  WITH CHECK (updated_by=hr.actor_id()
    AND hr.recruitment_scope_access(company_id,NULL,'recruitment.approval_policy.manage'));

CREATE POLICY recruitment_level_read ON hr.recruitment_approval_level
  FOR SELECT USING (EXISTS (
    SELECT 1 FROM hr.membership m JOIN hr.app_user u ON u.id=m.user_id
    WHERE m.company_id=recruitment_approval_level.company_id
      AND m.user_id=hr.actor_id() AND u.disabled_at IS NULL));
CREATE POLICY recruitment_level_manage ON hr.recruitment_approval_level
  FOR ALL USING (hr.recruitment_scope_access(company_id,NULL,'recruitment.approval_policy.manage'))
  WITH CHECK (hr.recruitment_scope_access(company_id,NULL,'recruitment.approval_policy.manage'));

CREATE POLICY recruitment_policy_event_read ON hr.recruitment_approval_policy_event
  FOR SELECT USING (hr.recruitment_scope_access(company_id,NULL,'recruitment.approval_policy.manage'));
CREATE POLICY recruitment_policy_event_insert ON hr.recruitment_approval_policy_event
  FOR INSERT WITH CHECK (actor_id=hr.actor_id()
    AND hr.recruitment_scope_access(company_id,NULL,'recruitment.approval_policy.manage'));

CREATE POLICY recruitment_request_read ON hr.recruitment_request
  FOR SELECT USING (hr.recruitment_request_has_access(company_id,id,'recruitment.request.read'));
CREATE POLICY recruitment_request_create ON hr.recruitment_request
  FOR INSERT WITH CHECK (created_by=hr.actor_id() AND last_changed_by=hr.actor_id()
    AND status='draft' AND version=1 AND last_change_kind='create'
    AND hr.recruitment_scope_access(company_id,branch_id,'recruitment.request.manage'));
CREATE POLICY recruitment_request_change ON hr.recruitment_request
  FOR UPDATE USING (
    hr.recruitment_request_has_access(company_id,id,'recruitment.request.manage')
    OR EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
      WHERE s.company_id=recruitment_request.company_id
        AND s.request_id=recruitment_request.id
        AND ((s.decision IS NULL
            AND hr.recruitment_request_has_access(company_id,id,s.permission))
          OR (s.actor_id=hr.actor_id()
            AND s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
            AND s.decision IS NOT NULL))))
  WITH CHECK (last_changed_by=hr.actor_id()
    AND (hr.recruitment_request_has_access(company_id,id,'recruitment.request.manage')
      OR EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
        WHERE s.company_id=recruitment_request.company_id
          AND s.request_id=recruitment_request.id
          AND ((s.decision IS NULL
              AND hr.recruitment_request_has_access(company_id,id,s.permission))
            OR (s.actor_id=hr.actor_id()
              AND s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
              AND s.decision IS NOT NULL)))));

CREATE FUNCTION hr.recruitment_reservation_access(
  p_company uuid,p_request uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_reservation_access$
  SELECT COALESCE((
    SELECT hr.recruitment_request_has_access(
        r.company_id,r.id,'recruitment.request.read')
      OR hr.recruitment_any_approver_access(r.company_id,r.branch_id)
    FROM hr.recruitment_request r
    WHERE r.company_id=p_company AND r.id=p_request
  ),false)
$recruitment_reservation_access$;
REVOKE ALL ON FUNCTION hr.recruitment_reservation_access(uuid,uuid) FROM PUBLIC;
CREATE POLICY recruitment_reservation_read ON hr.recruitment_headcount_reservation
  FOR SELECT USING (hr.recruitment_reservation_access(company_id,request_id));
CREATE POLICY recruitment_reservation_insert ON hr.recruitment_headcount_reservation
  FOR INSERT WITH CHECK (
    hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage')
    OR EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
      WHERE s.company_id=recruitment_headcount_reservation.company_id
        AND s.request_id=recruitment_headcount_reservation.request_id
        AND s.actor_id=hr.actor_id()
        AND s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
        AND s.decision='approved'));
CREATE POLICY recruitment_reservation_update ON hr.recruitment_headcount_reservation
  FOR UPDATE USING (hr.recruitment_request_has_access(
    company_id,request_id,'recruitment.request.manage'))
  WITH CHECK (hr.recruitment_request_has_access(
    company_id,request_id,'recruitment.request.manage'));

CREATE POLICY recruitment_step_read ON hr.recruitment_approval_step
  FOR SELECT USING (hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.read'));
CREATE POLICY recruitment_step_insert ON hr.recruitment_approval_step
  FOR INSERT WITH CHECK (decision IS NULL
    AND hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage'));
CREATE POLICY recruitment_step_decide ON hr.recruitment_approval_step
  FOR UPDATE USING (decision IS NULL
    AND hr.recruitment_request_has_access(company_id,request_id,permission))
  WITH CHECK (decision IS NOT NULL AND actor_id=hr.actor_id()
    AND hr.recruitment_request_has_access(company_id,request_id,permission));

CREATE POLICY recruitment_event_read ON hr.recruitment_event
  FOR SELECT USING (hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.read'));
CREATE POLICY recruitment_event_insert ON hr.recruitment_event
  FOR INSERT WITH CHECK (actor_id=hr.actor_id()
    AND (hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage')
      OR hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.read')
      OR EXISTS (SELECT 1 FROM hr.recruitment_approval_step s
        WHERE s.company_id=recruitment_event.company_id
          AND s.request_id=recruitment_event.request_id
          AND s.actor_id=hr.actor_id()
          AND s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
          AND s.decision IS NOT NULL)));
