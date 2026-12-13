-- F08 staffing plans: company-level periods with branch-scoped department lines.
CREATE TABLE hr.staffing_plan (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  period_start date NOT NULL,
  period_end date NOT NULL,
  status text NOT NULL DEFAULT 'draft'
    CHECK (status IN ('draft','archived')),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  archived_at timestamptz,
  UNIQUE(company_id,id),
  CHECK (period_end >= period_start),
  CHECK ((status='archived') = (archived_at IS NOT NULL))
);
CREATE INDEX staffing_plan_company_period_idx
  ON hr.staffing_plan(company_id,period_start DESC,id);
CREATE INDEX staffing_plan_company_status_period_idx
  ON hr.staffing_plan(company_id,status,period_start DESC,id);

CREATE FUNCTION hr.deny_staffing_plan_delete()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $function$
BEGIN
  RAISE EXCEPTION 'staffing plans are archived, not deleted' USING ERRCODE='42501';
END
$function$;
REVOKE ALL ON FUNCTION hr.deny_staffing_plan_delete() FROM PUBLIC;
CREATE TRIGGER staffing_plan_no_delete
  BEFORE DELETE ON hr.staffing_plan
  FOR EACH ROW EXECUTE FUNCTION hr.deny_staffing_plan_delete();

CREATE TABLE hr.staffing_plan_line (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  plan_id uuid NOT NULL,
  department_id uuid NOT NULL,
  job_title_id uuid,
  planned_headcount integer NOT NULL CHECK (planned_headcount >= 0),
  budget_amount numeric NOT NULL CHECK (
    budget_amount >= 0 AND scale(budget_amount) <= 4
    AND budget_amount < 10000000000000000),
  budget_currency text NOT NULL CHECK (budget_currency IN ('USD','LBP')),
  need_note text CHECK (
    need_note IS NULL OR
    (length(need_note) BETWEEN 1 AND 1000 AND need_note=trim(need_note))),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,plan_id,department_id),
  FOREIGN KEY(company_id,plan_id)
    REFERENCES hr.staffing_plan(company_id,id),
  FOREIGN KEY(company_id,department_id)
    REFERENCES hr.organization_unit(company_id,id),
  FOREIGN KEY(company_id,job_title_id)
    REFERENCES hr.job_title(company_id,id)
);
CREATE INDEX staffing_plan_line_company_department_idx
  ON hr.staffing_plan_line(company_id,department_id,plan_id);
CREATE INDEX staffing_plan_line_plan_idx
  ON hr.staffing_plan_line(company_id,plan_id,department_id);

CREATE FUNCTION hr.staffing_plan_department_access(
  p_company_id uuid,p_department_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT p_permission IN ('staffing_plan.read','staffing_plan.manage')
    AND EXISTS (
      SELECT 1 FROM hr.organization_unit d
      LEFT JOIN hr.branch b
        ON b.company_id=d.company_id AND b.id=d.branch_id
      WHERE d.company_id=p_company_id AND d.id=p_department_id
        AND d.kind='department' AND d.archived_at IS NULL
        AND (d.branch_id IS NULL OR (b.id IS NOT NULL AND b.archived_at IS NULL))
        AND (
          hr.can_access(p_company_id,'staffing_plan.manage')
          OR (p_permission='staffing_plan.read'
            AND hr.can_access(p_company_id,'staffing_plan.read'))
          OR (d.branch_id IS NOT NULL AND (
            hr.can_access_branch(p_company_id,d.branch_id,'staffing_plan.manage')
            OR (p_permission='staffing_plan.read'
              AND hr.can_access_branch(p_company_id,d.branch_id,'staffing_plan.read'))
          ))
        )
    )
$$;
REVOKE ALL ON FUNCTION hr.staffing_plan_department_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.staffing_plan_department_scope(
  p_company_id uuid,p_department_id uuid,p_permission text
) RETURNS TABLE(branch_id uuid)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  scoped_branch uuid;
BEGIN
  IF p_permission NOT IN ('staffing_plan.read','staffing_plan.manage') THEN
    RETURN;
  END IF;
  SELECT d.branch_id INTO scoped_branch
  FROM hr.organization_unit d
  WHERE d.company_id=p_company_id AND d.id=p_department_id
    AND d.kind='department' AND d.archived_at IS NULL
  FOR SHARE;
  IF NOT FOUND OR NOT hr.staffing_plan_department_access(
    p_company_id,p_department_id,p_permission) THEN
    RETURN;
  END IF;
  RETURN QUERY SELECT scoped_branch;
END
$$;
REVOKE ALL ON FUNCTION hr.staffing_plan_department_scope(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.staffing_plan_any_department_access(
  p_company_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT p_permission IN ('staffing_plan.read','staffing_plan.manage')
    AND EXISTS (
      SELECT 1 FROM hr.organization_unit d
      WHERE d.company_id=p_company_id AND d.kind='department'
        AND d.archived_at IS NULL
        AND hr.staffing_plan_department_access(
          p_company_id,d.id,p_permission)
    )
$$;
REVOKE ALL ON FUNCTION hr.staffing_plan_any_department_access(uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.staffing_plan_is_draft(
  p_company_id uuid,p_plan_id uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (
    SELECT 1 FROM hr.staffing_plan p
    WHERE p.company_id=p_company_id AND p.id=p_plan_id AND p.status='draft'
  )
$$;
REVOKE ALL ON FUNCTION hr.staffing_plan_is_draft(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.staffing_plan_plan_scope(
  p_company_id uuid,p_plan_id uuid,p_permission text
) RETURNS TABLE(branch_id uuid)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  department record;
  scoped_branch uuid;
  scoped_branches uuid[] := ARRAY[]::uuid[];
  line_count integer := 0;
BEGIN
  IF p_permission <> 'staffing_plan.manage' THEN
    RETURN;
  END IF;
  PERFORM 1 FROM hr.staffing_plan p
  WHERE p.company_id=p_company_id AND p.id=p_plan_id
  FOR SHARE;
  IF NOT FOUND THEN
    RETURN;
  END IF;
  IF hr.can_access(p_company_id,'staffing_plan.manage') THEN
    RETURN QUERY SELECT NULL::uuid;
    RETURN;
  END IF;
  FOR department IN
    SELECT l.department_id
    FROM hr.staffing_plan_line l
    WHERE l.company_id=p_company_id AND l.plan_id=p_plan_id
    ORDER BY l.department_id
    FOR SHARE
  LOOP
    line_count := line_count + 1;
    SELECT s.branch_id INTO scoped_branch
    FROM hr.staffing_plan_department_scope(
      p_company_id,department.department_id,'staffing_plan.manage') s;
    IF NOT FOUND OR scoped_branch IS NULL THEN
      RETURN;
    END IF;
    IF NOT (scoped_branch=ANY(scoped_branches)) THEN
      scoped_branches := array_append(scoped_branches,scoped_branch);
    END IF;
  END LOOP;
  IF line_count=0 THEN
    RETURN;
  END IF;
  RETURN QUERY SELECT unnest(scoped_branches);
END
$$;
REVOKE ALL ON FUNCTION hr.staffing_plan_plan_scope(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.staffing_plan_plan_access(
  p_company_id uuid,p_plan_id uuid,p_permission text
) RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF p_permission='staffing_plan.manage' THEN
    RETURN EXISTS (
      SELECT 1 FROM hr.staffing_plan_plan_scope(
        p_company_id,p_plan_id,'staffing_plan.manage')
    );
  END IF;
  IF p_permission<>'staffing_plan.read' THEN
    RETURN false;
  END IF;
  IF hr.can_access(p_company_id,'staffing_plan.read')
    OR hr.can_access(p_company_id,'staffing_plan.manage') THEN
    RETURN EXISTS (
      SELECT 1 FROM hr.staffing_plan p
      WHERE p.company_id=p_company_id AND p.id=p_plan_id
    );
  END IF;
  IF EXISTS (
    SELECT 1 FROM hr.staffing_plan_line l
    WHERE l.company_id=p_company_id AND l.plan_id=p_plan_id
      AND hr.staffing_plan_department_access(
        p_company_id,l.department_id,'staffing_plan.read')
  ) THEN
    RETURN true;
  END IF;
  IF EXISTS (
    SELECT 1 FROM hr.staffing_plan_line l
    WHERE l.company_id=p_company_id AND l.plan_id=p_plan_id
  ) THEN
    RETURN false;
  END IF;
  RETURN EXISTS (
    SELECT 1 FROM hr.staffing_plan p
    WHERE p.company_id=p_company_id AND p.id=p_plan_id
      AND hr.staffing_plan_any_department_access(
        p_company_id,'staffing_plan.read')
  );
END
$$;
REVOKE ALL ON FUNCTION hr.staffing_plan_plan_access(uuid,uuid,text) FROM PUBLIC;

ALTER TABLE hr.staffing_plan ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.staffing_plan_line ENABLE ROW LEVEL SECURITY;

CREATE POLICY staffing_plan_read ON hr.staffing_plan FOR SELECT USING (
  hr.staffing_plan_plan_access(company_id,id,'staffing_plan.read')
  OR hr.staffing_plan_plan_access(company_id,id,'staffing_plan.manage')
);
CREATE POLICY staffing_plan_create ON hr.staffing_plan FOR INSERT WITH CHECK (
  hr.can_access(company_id,'staffing_plan.manage')
);
CREATE POLICY staffing_plan_edit ON hr.staffing_plan FOR UPDATE
  USING (
    hr.staffing_plan_plan_access(company_id,id,'staffing_plan.manage')
    OR EXISTS (
      SELECT 1 FROM hr.staffing_plan_line l
      WHERE l.company_id=staffing_plan.company_id
        AND l.plan_id=staffing_plan.id
        AND hr.staffing_plan_department_access(
          l.company_id,l.department_id,'staffing_plan.manage')
    )
  )
  WITH CHECK (
    hr.staffing_plan_plan_access(company_id,id,'staffing_plan.manage')
    OR EXISTS (
      SELECT 1 FROM hr.staffing_plan_line l
      WHERE l.company_id=staffing_plan.company_id
        AND l.plan_id=staffing_plan.id
        AND hr.staffing_plan_department_access(
          l.company_id,l.department_id,'staffing_plan.manage')
    )
  );

CREATE POLICY staffing_plan_line_read ON hr.staffing_plan_line FOR SELECT USING (
  hr.staffing_plan_department_access(company_id,department_id,'staffing_plan.read')
);
CREATE POLICY staffing_plan_line_create ON hr.staffing_plan_line FOR INSERT WITH CHECK (
  created_by=hr.actor_id() AND updated_by=hr.actor_id()
  AND hr.staffing_plan_department_access(
    company_id,department_id,'staffing_plan.manage')
  AND hr.staffing_plan_is_draft(company_id,plan_id)
);
CREATE POLICY staffing_plan_line_edit ON hr.staffing_plan_line FOR UPDATE
  USING (
    hr.staffing_plan_department_access(company_id,department_id,'staffing_plan.manage')
    AND hr.staffing_plan_is_draft(company_id,plan_id)
  )
  WITH CHECK (
    hr.staffing_plan_department_access(company_id,department_id,'staffing_plan.manage')
    AND hr.staffing_plan_is_draft(company_id,plan_id)
  );

CREATE FUNCTION hr.guard_staffing_plan()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  line_version_bump boolean := false;
BEGIN
  IF NULLIF(current_setting('hr.operation_id',true),'') IS NULL
    OR NEW.updated_by IS DISTINCT FROM hr.actor_id()
    OR (TG_OP='INSERT' AND NEW.created_by IS DISTINCT FROM hr.actor_id()) THEN
    RAISE EXCEPTION 'staffing plan write context invalid' USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.version<>1 OR NEW.status<>'draft' OR NEW.archived_at IS NOT NULL
      OR NOT hr.can_access(NEW.company_id,'staffing_plan.manage') THEN
      RAISE EXCEPTION 'staffing plan create denied' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
  END IF;
  line_version_bump :=
    current_setting('hr.staffing_plan_line_write',true)=OLD.id::text;
  IF NEW.id IS DISTINCT FROM OLD.id
    OR NEW.company_id IS DISTINCT FROM OLD.company_id
    OR NEW.created_by IS DISTINCT FROM OLD.created_by
    OR NEW.created_at IS DISTINCT FROM OLD.created_at
    OR NEW.version<>OLD.version+1 THEN
    RAISE EXCEPTION 'staffing plan version conflict' USING ERRCODE='P0409';
  END IF;
  IF line_version_bump THEN
    IF OLD.status<>'draft' OR NEW.status IS DISTINCT FROM OLD.status
      OR NEW.period_start IS DISTINCT FROM OLD.period_start
      OR NEW.period_end IS DISTINCT FROM OLD.period_end
      OR NEW.archived_at IS DISTINCT FROM OLD.archived_at
      OR NOT EXISTS (
        SELECT 1 FROM hr.staffing_plan_line l
        WHERE l.company_id=OLD.company_id AND l.plan_id=OLD.id
          AND hr.staffing_plan_department_access(
            l.company_id,l.department_id,'staffing_plan.manage')
      ) THEN
      RAISE EXCEPTION 'staffing plan line version bump denied' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
  END IF;
  IF NOT hr.staffing_plan_plan_access(
      OLD.company_id,OLD.id,'staffing_plan.manage')
    OR OLD.status<>'draft'
    OR NEW.status NOT IN ('draft','archived')
    OR (NEW.status='archived' AND NEW.archived_at IS NULL)
    OR (NEW.status='draft' AND NEW.archived_at IS NOT NULL) THEN
    RAISE EXCEPTION 'staffing plan state or scope conflict' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_staffing_plan() FROM PUBLIC;
CREATE TRIGGER staffing_plan_write_guard
  BEFORE INSERT OR UPDATE ON hr.staffing_plan
  FOR EACH ROW EXECUTE FUNCTION hr.guard_staffing_plan();

CREATE FUNCTION hr.guard_staffing_plan_line()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  parent_status text;
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'staffing plan lines are not deleted' USING ERRCODE='42501';
  END IF;
  IF NULLIF(current_setting('hr.operation_id',true),'') IS NULL
    OR NEW.updated_by IS DISTINCT FROM hr.actor_id()
    OR (TG_OP='INSERT' AND NEW.created_by IS DISTINCT FROM hr.actor_id())
    OR NOT hr.staffing_plan_department_access(
      NEW.company_id,NEW.department_id,'staffing_plan.manage') THEN
    RAISE EXCEPTION 'staffing plan line access denied' USING ERRCODE='42501';
  END IF;
  SELECT p.status INTO parent_status FROM hr.staffing_plan p
  WHERE p.company_id=NEW.company_id AND p.id=NEW.plan_id
  FOR SHARE;
  IF NOT FOUND OR parent_status<>'draft' THEN
    RAISE EXCEPTION 'staffing plan line parent unavailable' USING ERRCODE='P0409';
  END IF;
  IF NEW.job_title_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.job_title t
    WHERE t.company_id=NEW.company_id AND t.id=NEW.job_title_id
      AND t.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'staffing plan job title unavailable' USING ERRCODE='P0409';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.version<>1 THEN
      RAISE EXCEPTION 'staffing plan line version conflict' USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.id IS DISTINCT FROM OLD.id
    OR NEW.company_id IS DISTINCT FROM OLD.company_id
    OR NEW.plan_id IS DISTINCT FROM OLD.plan_id
    OR NEW.department_id IS DISTINCT FROM OLD.department_id
    OR NEW.created_by IS DISTINCT FROM OLD.created_by
    OR NEW.created_at IS DISTINCT FROM OLD.created_at
    OR NEW.version<>OLD.version+1 THEN
    RAISE EXCEPTION 'staffing plan line is immutable or stale' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_staffing_plan_line() FROM PUBLIC;
CREATE TRIGGER staffing_plan_line_write_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.staffing_plan_line
  FOR EACH ROW EXECUTE FUNCTION hr.guard_staffing_plan_line();
