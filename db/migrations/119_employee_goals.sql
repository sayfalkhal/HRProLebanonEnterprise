CREATE TABLE hr.employee_goal (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  scope_kind text NOT NULL CHECK (scope_kind IN ('employee','team','branch','company')),
  employee_id uuid,
  team_id uuid,
  branch_id uuid,
  status text NOT NULL CHECK (status IN
    ('draft','assigned','submitted','approved','closed')),
  version integer NOT NULL CHECK (version > 0),
  current_revision integer NOT NULL CHECK (current_revision > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,team_id) REFERENCES hr.organization_unit(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  CHECK (
    (scope_kind='employee' AND employee_id IS NOT NULL
      AND team_id IS NULL AND branch_id IS NULL)
    OR (scope_kind='team' AND employee_id IS NULL
      AND team_id IS NOT NULL AND branch_id IS NULL)
    OR (scope_kind='branch' AND employee_id IS NULL
      AND team_id IS NULL AND branch_id IS NOT NULL)
    OR (scope_kind='company' AND employee_id IS NULL
      AND team_id IS NULL AND branch_id IS NULL)
  )
);
CREATE INDEX employee_goal_employee_period_idx
  ON hr.employee_goal(company_id,employee_id,status,updated_at DESC)
  WHERE employee_id IS NOT NULL;
CREATE INDEX employee_goal_branch_period_idx
  ON hr.employee_goal(company_id,branch_id,status,updated_at DESC)
  WHERE branch_id IS NOT NULL;
CREATE INDEX employee_goal_team_period_idx
  ON hr.employee_goal(company_id,team_id,status,updated_at DESC)
  WHERE team_id IS NOT NULL;

CREATE TABLE hr.employee_goal_revision (
  company_id uuid NOT NULL,
  goal_id uuid NOT NULL,
  revision integer NOT NULL CHECK (revision > 0),
  title_ciphertext bytea NOT NULL CHECK (
    octet_length(title_ciphertext) BETWEEN 32 AND 8192),
  description_ciphertext bytea CHECK (description_ciphertext IS NULL OR
    octet_length(description_ciphertext) BETWEEN 32 AND 16384),
  period_start date NOT NULL,
  period_end date NOT NULL,
  effective_from date NOT NULL,
  baseline numeric(20,8) NOT NULL CHECK (
    abs(baseline) < 1000000000000 AND baseline=trunc(baseline,8)),
  target numeric(20,8) NOT NULL CHECK (
    abs(target) < 1000000000000 AND target=trunc(target,8)),
  unit text NOT NULL CHECK (unit ~ '^[A-Za-z0-9._%/-]{1,32}$'),
  direction text NOT NULL CHECK (direction IN ('higher_is_better','lower_is_better')),
  source_kind text NOT NULL CHECK (source_kind='manual'),
  weight_percent numeric(5,2) CHECK (
    weight_percent IS NULL OR weight_percent BETWEEN 0 AND 100),
  owner_employee_id uuid NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,goal_id,revision),
  FOREIGN KEY(company_id,goal_id) REFERENCES hr.employee_goal(company_id,id),
  FOREIGN KEY(company_id,owner_employee_id) REFERENCES hr.employee(company_id,id),
  CHECK (period_end>=period_start),
  CHECK (effective_from BETWEEN period_start AND period_end)
);
CREATE INDEX employee_goal_revision_asof_idx
  ON hr.employee_goal_revision(company_id,goal_id,effective_from DESC,revision DESC);

CREATE TABLE hr.employee_goal_revision_participant (
  company_id uuid NOT NULL,
  goal_id uuid NOT NULL,
  revision integer NOT NULL,
  employee_id uuid NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,goal_id,revision,employee_id),
  FOREIGN KEY(company_id,goal_id,revision)
    REFERENCES hr.employee_goal_revision(company_id,goal_id,revision),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);

CREATE TABLE hr.employee_goal_actual (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  goal_id uuid NOT NULL,
  actual_sequence integer NOT NULL CHECK (actual_sequence > 0),
  goal_version integer NOT NULL CHECK (goal_version > 0),
  revision integer NOT NULL CHECK (revision > 0),
  effective_on date NOT NULL,
  actual numeric(20,8) NOT NULL CHECK (
    abs(actual) < 1000000000000 AND actual=trunc(actual,8)),
  source_kind text NOT NULL CHECK (source_kind='manual'),
  source_reference text CHECK (source_reference IS NULL OR
    (length(trim(source_reference)) BETWEEN 1 AND 240
      AND source_reference !~ '[[:cntrl:]]')),
  note_ciphertext bytea CHECK (note_ciphertext IS NULL OR
    octet_length(note_ciphertext) BETWEEN 32 AND 16384),
  submitted_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  submitted_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,goal_id,actual_sequence),
  FOREIGN KEY(company_id,goal_id) REFERENCES hr.employee_goal(company_id,id),
  FOREIGN KEY(company_id,goal_id,revision)
    REFERENCES hr.employee_goal_revision(company_id,goal_id,revision)
);
CREATE INDEX employee_goal_actual_history_idx
  ON hr.employee_goal_actual(company_id,goal_id,actual_sequence DESC);

CREATE TABLE hr.employee_goal_review (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  goal_id uuid NOT NULL,
  actual_id uuid NOT NULL,
  goal_version integer NOT NULL CHECK (goal_version > 0),
  decision text NOT NULL CHECK (decision IN ('approve','reject')),
  note_ciphertext bytea CHECK (note_ciphertext IS NULL OR
    octet_length(note_ciphertext) BETWEEN 32 AND 16384),
  reviewer_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  reviewed_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,actual_id),
  FOREIGN KEY(company_id,goal_id) REFERENCES hr.employee_goal(company_id,id),
  FOREIGN KEY(company_id,actual_id) REFERENCES hr.employee_goal_actual(company_id,id)
);

CREATE TABLE hr.employee_goal_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  goal_id uuid NOT NULL,
  version integer NOT NULL CHECK (version > 0),
  event_type text NOT NULL CHECK (event_type IN
    ('created','revised','assigned','actual_submitted','review_approved',
     'review_rejected','closed')),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  details jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (
    jsonb_typeof(details)='object' AND octet_length(details::text)<=4096),
  operation_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,goal_id,version),
  FOREIGN KEY(company_id,goal_id) REFERENCES hr.employee_goal(company_id,id)
);
CREATE INDEX employee_goal_event_history_idx
  ON hr.employee_goal_event(company_id,goal_id,version DESC);

CREATE FUNCTION hr.employee_goal_has_access(
  p_company_id uuid,p_goal_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT COALESCE((
    SELECT CASE
      WHEN p_permission NOT IN ('employee.manage','employee.read_sensitive') THEN false
      WHEN g.scope_kind='employee' THEN hr.employee_has_access(
        g.company_id,g.employee_id,p_permission)
      WHEN g.scope_kind='team' THEN EXISTS (
        SELECT 1 FROM hr.organization_unit u
        WHERE u.company_id=g.company_id AND u.id=g.team_id
          AND u.kind='team' AND u.archived_at IS NULL
          AND (hr.can_access(g.company_id,p_permission)
            OR (u.branch_id IS NOT NULL AND hr.can_access_branch(
              g.company_id,u.branch_id,p_permission))))
      WHEN g.scope_kind='branch' THEN hr.can_access(g.company_id,p_permission)
        OR hr.can_access_branch(g.company_id,g.branch_id,p_permission)
      WHEN g.scope_kind='company' THEN hr.can_access(g.company_id,p_permission)
      ELSE false
    END
    FROM hr.employee_goal g
    WHERE g.company_id=p_company_id AND g.id=p_goal_id
  ),false)
$$;
REVOKE ALL ON FUNCTION hr.employee_goal_has_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.employee_goal_team_branch(
  p_company_id uuid,p_team_id uuid,p_permission text
) RETURNS TABLE(branch_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT u.branch_id FROM hr.organization_unit u
  WHERE p_permission IN ('employee.manage','employee.read_sensitive')
    AND u.company_id=p_company_id AND u.id=p_team_id
    AND u.kind='team' AND u.archived_at IS NULL
    AND (hr.can_access(u.company_id,p_permission)
      OR (u.branch_id IS NOT NULL AND hr.can_access_branch(
        u.company_id,u.branch_id,p_permission)))
$$;
REVOKE ALL ON FUNCTION hr.employee_goal_team_branch(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.employee_goal_branch_scope(
  p_company_id uuid,p_branch_id uuid,p_permission text
) RETURNS TABLE(branch_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT b.id FROM hr.branch b
  WHERE p_permission IN ('employee.manage','employee.read_sensitive')
    AND b.company_id=p_company_id AND b.id=p_branch_id AND b.archived_at IS NULL
    AND (hr.can_access(b.company_id,p_permission)
      OR hr.can_access_branch(b.company_id,b.id,p_permission))
$$;
REVOKE ALL ON FUNCTION hr.employee_goal_branch_scope(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.employee_goal_employee_scope(
  p_company_id uuid,p_employee_id uuid,p_permission text
) RETURNS TABLE(branch_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT e.branch_id FROM hr.employee e
  WHERE p_permission IN ('employee.manage','employee.read_sensitive')
    AND e.company_id=p_company_id AND e.id=p_employee_id
    AND e.archived_at IS NULL
    AND hr.employee_has_access(e.company_id,e.id,p_permission)
$$;
REVOKE ALL ON FUNCTION hr.employee_goal_employee_scope(uuid,uuid,text) FROM PUBLIC;

ALTER TABLE hr.employee_goal ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_goal_revision ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_goal_revision_participant ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_goal_actual ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_goal_review ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_goal_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY employee_goal_read ON hr.employee_goal FOR SELECT USING (
  hr.employee_goal_has_access(company_id,id,'employee.read_sensitive'));
CREATE POLICY employee_goal_create ON hr.employee_goal FOR INSERT WITH CHECK (
  created_by=hr.actor_id() AND status='draft' AND version=1
  AND current_revision=1);
CREATE POLICY employee_goal_transition ON hr.employee_goal FOR UPDATE
  USING (hr.employee_goal_has_access(company_id,id,'employee.manage')
    AND hr.employee_goal_has_access(company_id,id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_goal_has_access(company_id,id,'employee.manage')
    AND hr.employee_goal_has_access(company_id,id,'employee.read_sensitive'));

CREATE POLICY employee_goal_revision_read ON hr.employee_goal_revision FOR SELECT
  USING (hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));
CREATE POLICY employee_goal_revision_append ON hr.employee_goal_revision FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.manage')
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));

CREATE POLICY employee_goal_participant_read
  ON hr.employee_goal_revision_participant FOR SELECT
  USING (hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));
CREATE POLICY employee_goal_participant_append
  ON hr.employee_goal_revision_participant FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.manage')
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));

CREATE POLICY employee_goal_actual_read ON hr.employee_goal_actual FOR SELECT
  USING (hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));
CREATE POLICY employee_goal_actual_append ON hr.employee_goal_actual FOR INSERT
  WITH CHECK (submitted_by=hr.actor_id()
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.manage')
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));

CREATE POLICY employee_goal_review_read ON hr.employee_goal_review FOR SELECT
  USING (hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));
CREATE POLICY employee_goal_review_append ON hr.employee_goal_review FOR INSERT
  WITH CHECK (reviewer_id=hr.actor_id()
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.manage')
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));

CREATE POLICY employee_goal_event_read ON hr.employee_goal_event FOR SELECT
  USING (hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));
CREATE POLICY employee_goal_event_append ON hr.employee_goal_event FOR INSERT
  WITH CHECK (actor_id=hr.actor_id()
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.manage')
    AND hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'));
CREATE FUNCTION hr.guard_employee_goal()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  current_branch uuid;
  team_kind text;
  team_branch uuid;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.created_by IS DISTINCT FROM hr.actor_id() OR NEW.version<>1
      OR NEW.current_revision<>1 OR NEW.status<>'draft'
      OR NULLIF(current_setting('hr.operation_id',true),'') IS NULL THEN
      RAISE EXCEPTION 'invalid goal creator/version' USING ERRCODE='42501';
    END IF;
    IF NEW.scope_kind='employee' THEN
      SELECT branch_id INTO current_branch FROM hr.employee
      WHERE company_id=NEW.company_id AND id=NEW.employee_id
        AND archived_at IS NULL FOR SHARE;
      IF NOT FOUND OR NOT hr.employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.manage')
        OR NOT hr.employee_has_access(
          NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
        RAISE EXCEPTION 'goal scope denied' USING ERRCODE='42501';
      END IF;
    ELSIF NEW.scope_kind='branch' THEN
      PERFORM 1 FROM hr.branch b WHERE b.company_id=NEW.company_id
        AND b.id=NEW.branch_id AND b.archived_at IS NULL FOR SHARE;
      IF NOT FOUND OR NOT (hr.can_access(NEW.company_id,'employee.manage')
        OR hr.can_access_branch(NEW.company_id,NEW.branch_id,'employee.manage'))
        OR NOT (hr.can_access(NEW.company_id,'employee.read_sensitive')
          OR hr.can_access_branch(NEW.company_id,NEW.branch_id,'employee.read_sensitive')) THEN
        RAISE EXCEPTION 'goal scope denied' USING ERRCODE='42501';
      END IF;
    ELSIF NEW.scope_kind='team' THEN
      SELECT kind,branch_id INTO team_kind,team_branch FROM hr.organization_unit
      WHERE company_id=NEW.company_id AND id=NEW.team_id
        AND archived_at IS NULL FOR SHARE;
      IF NOT FOUND OR team_kind<>'team'
        OR NOT (hr.can_access(NEW.company_id,'employee.manage')
          OR (team_branch IS NOT NULL AND hr.can_access_branch(
            NEW.company_id,team_branch,'employee.manage')))
        OR NOT (hr.can_access(NEW.company_id,'employee.read_sensitive')
          OR (team_branch IS NOT NULL AND hr.can_access_branch(
            NEW.company_id,team_branch,'employee.read_sensitive'))) THEN
        RAISE EXCEPTION 'goal scope denied' USING ERRCODE='42501';
      END IF;
    ELSIF NOT (hr.can_access(NEW.company_id,'employee.manage')
      AND hr.can_access(NEW.company_id,'employee.read_sensitive')) THEN
      RAISE EXCEPTION 'goal scope denied' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.company_id IS DISTINCT FROM OLD.company_id
    OR NEW.scope_kind IS DISTINCT FROM OLD.scope_kind
    OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
    OR NEW.team_id IS DISTINCT FROM OLD.team_id
    OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
    OR NEW.created_by IS DISTINCT FROM OLD.created_by
    OR NEW.created_at IS DISTINCT FROM OLD.created_at
    OR NEW.version<>OLD.version+1
    OR NULLIF(current_setting('hr.operation_id',true),'') IS NULL
    OR NOT hr.employee_goal_has_access(OLD.company_id,OLD.id,'employee.manage')
    OR NOT hr.employee_goal_has_access(OLD.company_id,OLD.id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'goal version/scope conflict' USING ERRCODE='P0409';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM hr.employee_goal_revision r
      WHERE r.company_id=NEW.company_id AND r.goal_id=NEW.id
        AND r.revision=NEW.current_revision) THEN
    RAISE EXCEPTION 'current goal revision missing' USING ERRCODE='P0409';
  END IF;
  IF NOT (
    (OLD.status='draft' AND NEW.status IN ('draft','assigned'))
    OR (OLD.status='assigned' AND NEW.status IN ('assigned','submitted'))
    OR (OLD.status='submitted' AND NEW.status IN ('approved','assigned'))
    OR (OLD.status='approved' AND NEW.status='closed')
  ) THEN
    RAISE EXCEPTION 'goal transition conflict' USING ERRCODE='P0409';
  END IF;
  IF NEW.current_revision<OLD.current_revision OR
    NEW.current_revision>OLD.current_revision+1 THEN
    RAISE EXCEPTION 'goal revision conflict' USING ERRCODE='P0409';
  END IF;
  IF NEW.current_revision=OLD.current_revision+1 AND
      (NEW.status IS DISTINCT FROM OLD.status OR OLD.status NOT IN ('draft','assigned')
        OR EXISTS (SELECT 1 FROM hr.employee_goal_actual a
          WHERE a.company_id=OLD.company_id AND a.goal_id=OLD.id)) THEN
    RAISE EXCEPTION 'goal revision is locked' USING ERRCODE='P0409';
  END IF;
  IF NEW.status='approved' AND NOT EXISTS (
    SELECT 1 FROM hr.employee_goal_actual a
    JOIN hr.employee_goal_review r ON r.company_id=a.company_id
      AND r.actual_id=a.id AND r.goal_id=a.goal_id AND r.decision='approve'
    WHERE a.company_id=OLD.company_id AND a.goal_id=OLD.id
    ORDER BY a.actual_sequence DESC LIMIT 1
  ) THEN
    RAISE EXCEPTION 'goal approval event missing' USING ERRCODE='P0409';
  END IF;
  IF OLD.status='submitted' AND NEW.status='assigned' AND NOT EXISTS (
    SELECT 1 FROM hr.employee_goal_actual a
    JOIN hr.employee_goal_review r ON r.company_id=a.company_id
      AND r.actual_id=a.id AND r.goal_id=a.goal_id AND r.decision='reject'
    WHERE a.company_id=OLD.company_id AND a.goal_id=OLD.id
    ORDER BY a.actual_sequence DESC LIMIT 1
  ) THEN
    RAISE EXCEPTION 'goal rejection event missing' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_goal() FROM PUBLIC;
CREATE TRIGGER employee_goal_guard BEFORE INSERT OR UPDATE ON hr.employee_goal
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal();

CREATE FUNCTION hr.guard_employee_goal_revision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  goal_status text;
  current_revision integer;
  prior_effective date;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
    OR NULLIF(current_setting('hr.operation_id',true),'') IS NULL
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.manage')
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'goal revision access denied' USING ERRCODE='42501';
  END IF;
  SELECT status,current_revision INTO goal_status,current_revision
  FROM hr.employee_goal WHERE company_id=NEW.company_id AND id=NEW.goal_id FOR UPDATE;
  IF NOT FOUND OR goal_status NOT IN ('draft','assigned')
    OR (NEW.revision<>current_revision+1 AND NOT (
      NEW.revision=1 AND current_revision=1 AND NOT EXISTS (
        SELECT 1 FROM hr.employee_goal_revision r
        WHERE r.company_id=NEW.company_id AND r.goal_id=NEW.goal_id)))
    OR EXISTS (SELECT 1 FROM hr.employee_goal_actual a
      WHERE a.company_id=NEW.company_id AND a.goal_id=NEW.goal_id) THEN
    RAISE EXCEPTION 'goal revision conflict' USING ERRCODE='P0409';
  END IF;
  SELECT effective_from INTO prior_effective
  FROM hr.employee_goal_revision WHERE company_id=NEW.company_id
    AND goal_id=NEW.goal_id ORDER BY revision DESC LIMIT 1;
  IF FOUND AND NEW.effective_from<=prior_effective THEN
    RAISE EXCEPTION 'goal revision effective date conflict' USING ERRCODE='P0409';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM hr.employee e WHERE e.company_id=NEW.company_id
      AND e.id=NEW.owner_employee_id AND e.archived_at IS NULL
      AND hr.employee_has_access(e.company_id,e.id,'employee.read_sensitive')) THEN
    RAISE EXCEPTION 'goal owner unavailable' USING ERRCODE='P0409';
  END IF;
  IF EXISTS (SELECT 1 FROM hr.employee_goal g
      WHERE g.company_id=NEW.company_id AND g.id=NEW.goal_id
        AND g.scope_kind='employee' AND g.employee_id<>NEW.owner_employee_id) THEN
    RAISE EXCEPTION 'employee goal owner mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_goal_revision() FROM PUBLIC;
CREATE TRIGGER employee_goal_revision_guard BEFORE INSERT
  ON hr.employee_goal_revision FOR EACH ROW
  EXECUTE FUNCTION hr.guard_employee_goal_revision();

CREATE FUNCTION hr.prevent_employee_goal_append_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'goal history is append only' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.prevent_employee_goal_append_mutation() FROM PUBLIC;
CREATE TRIGGER employee_goal_revision_immutable BEFORE UPDATE OR DELETE
  ON hr.employee_goal_revision FOR EACH ROW
  EXECUTE FUNCTION hr.prevent_employee_goal_append_mutation();
CREATE TRIGGER employee_goal_participant_immutable BEFORE UPDATE OR DELETE
  ON hr.employee_goal_revision_participant FOR EACH ROW
  EXECUTE FUNCTION hr.prevent_employee_goal_append_mutation();
CREATE TRIGGER employee_goal_actual_immutable BEFORE UPDATE OR DELETE
  ON hr.employee_goal_actual FOR EACH ROW
  EXECUTE FUNCTION hr.prevent_employee_goal_append_mutation();
CREATE TRIGGER employee_goal_review_immutable BEFORE UPDATE OR DELETE
  ON hr.employee_goal_review FOR EACH ROW
  EXECUTE FUNCTION hr.prevent_employee_goal_append_mutation();
CREATE TRIGGER employee_goal_event_immutable BEFORE UPDATE OR DELETE
  ON hr.employee_goal_event FOR EACH ROW
  EXECUTE FUNCTION hr.prevent_employee_goal_append_mutation();

CREATE FUNCTION hr.guard_employee_goal_actual()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  goal_status text;
  goal_version integer;
  current_revision integer;
  period_start date;
  period_end date;
  revision_effective_from date;
  prior_sequence integer;
BEGIN
  IF NEW.submitted_by IS DISTINCT FROM hr.actor_id()
    OR NEW.operation_id IS DISTINCT FROM
      NULLIF(current_setting('hr.operation_id',true),'')::uuid
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.manage')
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'goal actual access denied' USING ERRCODE='42501';
  END IF;
  SELECT g.status,g.version,g.current_revision,
    r.period_start,r.period_end,r.effective_from
  INTO goal_status,goal_version,current_revision,
    period_start,period_end,revision_effective_from
  FROM hr.employee_goal g
  JOIN hr.employee_goal_revision r ON r.company_id=g.company_id
    AND r.goal_id=g.id AND r.revision=g.current_revision
  WHERE g.company_id=NEW.company_id AND g.id=NEW.goal_id FOR UPDATE OF g;
  IF NOT FOUND OR goal_status<>'assigned' OR goal_version+1<>NEW.goal_version
    OR current_revision<>NEW.revision
    OR NEW.effective_on NOT BETWEEN period_start AND period_end
    OR NEW.effective_on<revision_effective_from THEN
    RAISE EXCEPTION 'goal actual conflict' USING ERRCODE='P0409';
  END IF;
  SELECT COALESCE(MAX(actual_sequence),0) INTO prior_sequence
  FROM hr.employee_goal_actual WHERE company_id=NEW.company_id AND goal_id=NEW.goal_id;
  IF NEW.actual_sequence<>prior_sequence+1 OR EXISTS (
    SELECT 1 FROM hr.employee_goal_actual a
    LEFT JOIN hr.employee_goal_review rv ON rv.company_id=a.company_id
      AND rv.actual_id=a.id
    WHERE a.company_id=NEW.company_id AND a.goal_id=NEW.goal_id
      AND (rv.id IS NULL OR rv.decision='approve')) THEN
    RAISE EXCEPTION 'goal actual sequence conflict' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_goal_actual() FROM PUBLIC;
CREATE TRIGGER employee_goal_actual_guard BEFORE INSERT ON hr.employee_goal_actual
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_actual();

CREATE FUNCTION hr.guard_employee_goal_review()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  current_status text;
  current_version integer;
  goal_creator uuid;
  submitter uuid;
BEGIN
  IF NEW.reviewer_id IS DISTINCT FROM hr.actor_id()
    OR NEW.operation_id IS DISTINCT FROM
      NULLIF(current_setting('hr.operation_id',true),'')::uuid
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.manage')
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'goal review access denied' USING ERRCODE='42501';
  END IF;
  SELECT g.status,g.version,g.created_by,a.submitted_by
  INTO current_status,current_version,goal_creator,submitter
  FROM hr.employee_goal g JOIN hr.employee_goal_actual a
    ON a.company_id=g.company_id AND a.goal_id=g.id
  WHERE g.company_id=NEW.company_id AND g.id=NEW.goal_id
    AND a.id=NEW.actual_id
    AND a.actual_sequence=(SELECT MAX(latest.actual_sequence)
      FROM hr.employee_goal_actual latest
      WHERE latest.company_id=g.company_id AND latest.goal_id=g.id)
    AND NOT EXISTS (SELECT 1 FROM hr.employee_goal_review prior
      WHERE prior.company_id=a.company_id AND prior.actual_id=a.id)
    FOR UPDATE OF g,a;
  IF NOT FOUND OR current_status<>'submitted'
    OR NEW.goal_version<>current_version+1
    OR NEW.reviewer_id=goal_creator OR NEW.reviewer_id=submitter THEN
    RAISE EXCEPTION 'independent goal review required' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_goal_review() FROM PUBLIC;
CREATE TRIGGER employee_goal_review_guard BEFORE INSERT ON hr.employee_goal_review
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_review();

CREATE FUNCTION hr.guard_employee_goal_participant()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
    OR NULLIF(current_setting('hr.operation_id',true),'') IS NULL
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.manage')
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.read_sensitive')
    OR NOT EXISTS (SELECT 1 FROM hr.employee e
      WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
        AND e.archived_at IS NULL
        AND hr.employee_has_access(e.company_id,e.id,'employee.read_sensitive')) THEN
    RAISE EXCEPTION 'goal participant unavailable' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_goal_participant() FROM PUBLIC;
CREATE TRIGGER employee_goal_participant_guard BEFORE INSERT
  ON hr.employee_goal_revision_participant FOR EACH ROW
  EXECUTE FUNCTION hr.guard_employee_goal_participant();

CREATE FUNCTION hr.guard_employee_goal_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  goal_status text;
  goal_version integer;
BEGIN
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id()
    OR NEW.operation_id IS DISTINCT FROM
      NULLIF(current_setting('hr.operation_id',true),'')::uuid
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.manage')
    OR NOT hr.employee_goal_has_access(NEW.company_id,NEW.goal_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'goal event access denied' USING ERRCODE='42501';
  END IF;
  SELECT status,version INTO goal_status,goal_version FROM hr.employee_goal
  WHERE company_id=NEW.company_id AND id=NEW.goal_id;
  IF NOT FOUND OR NEW.version<>goal_version OR NOT (
    (NEW.event_type='created' AND goal_status='draft')
    OR (NEW.event_type='revised' AND goal_status IN ('draft','assigned'))
    OR (NEW.event_type='assigned' AND goal_status='assigned')
    OR (NEW.event_type='actual_submitted' AND goal_status='submitted')
    OR (NEW.event_type='review_approved' AND goal_status='approved')
    OR (NEW.event_type='review_rejected' AND goal_status='assigned')
    OR (NEW.event_type='closed' AND goal_status='closed')
  ) THEN
    RAISE EXCEPTION 'goal event/status mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.details - ARRAY['revision','actual_id','revision_version','decision']
      <> '{}'::jsonb THEN
    RAISE EXCEPTION 'goal event contains sensitive values' USING ERRCODE='23514';
  END IF;
  IF NEW.event_type IN ('created','revised') AND
      (NOT (NEW.details ? 'revision') OR
        (NEW.details->>'revision')::integer<>
          (SELECT current_revision FROM hr.employee_goal
            WHERE company_id=NEW.company_id AND id=NEW.goal_id)) THEN
    RAISE EXCEPTION 'goal revision event mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.event_type='actual_submitted' AND
      (NOT (NEW.details ? 'actual_id') OR
        NOT EXISTS (SELECT 1 FROM hr.employee_goal_actual a
          WHERE a.company_id=NEW.company_id AND a.goal_id=NEW.goal_id
            AND a.id=CAST(NEW.details->>'actual_id' AS uuid)
            AND a.submitted_by=NEW.actor_id
            AND a.revision=(NEW.details->>'revision_version')::integer)) THEN
    RAISE EXCEPTION 'goal submission event mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.event_type IN ('review_approved','review_rejected') AND
      (NOT (NEW.details ? 'actual_id') OR
        NEW.details->>'decision' IS DISTINCT FROM
          CASE WHEN NEW.event_type='review_approved' THEN 'approve' ELSE 'reject' END
        OR NOT EXISTS (SELECT 1 FROM hr.employee_goal_review r
          WHERE r.company_id=NEW.company_id AND r.goal_id=NEW.goal_id
            AND r.actual_id=CAST(NEW.details->>'actual_id' AS uuid)
            AND r.reviewer_id=NEW.actor_id
            AND r.decision=NEW.details->>'decision')) THEN
    RAISE EXCEPTION 'goal review event mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_goal_event() FROM PUBLIC;
CREATE TRIGGER employee_goal_event_guard BEFORE INSERT ON hr.employee_goal_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_event();

REVOKE UPDATE,DELETE ON hr.employee_goal_revision,
  hr.employee_goal_revision_participant,hr.employee_goal_actual,
  hr.employee_goal_review,hr.employee_goal_event FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT,UPDATE ON hr.employee_goal TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_goal_revision,hr.employee_goal_revision_participant,hr.employee_goal_actual,hr.employee_goal_review,hr.employee_goal_event TO hrpro_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.employee_goal_event_id_seq TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_goal_revision,hr.employee_goal_revision_participant,hr.employee_goal_actual,hr.employee_goal_review,hr.employee_goal_event FROM hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_goal_has_access(uuid,uuid,text) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_goal_team_branch(uuid,uuid,text) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_goal_branch_scope(uuid,uuid,text) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_goal_employee_scope(uuid,uuid,text) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT,UPDATE ON hr.employee_goal TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_goal_revision,hr.employee_goal_revision_participant,hr.employee_goal_actual,hr.employee_goal_review,hr.employee_goal_event TO hr_dev_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.employee_goal_event_id_seq TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_goal_revision,hr.employee_goal_revision_participant,hr.employee_goal_actual,hr.employee_goal_review,hr.employee_goal_event FROM hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_goal_has_access(uuid,uuid,text) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_goal_team_branch(uuid,uuid,text) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_goal_branch_scope(uuid,uuid,text) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_goal_employee_scope(uuid,uuid,text) TO hr_dev_api';
  END IF;
END
$$;
