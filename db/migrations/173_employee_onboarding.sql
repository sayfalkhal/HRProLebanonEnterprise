-- F14 onboarding templates and explicit starts for existing employees.
-- Progress, completion, and reminders are owned by T094.

CREATE TABLE hr.employee_onboarding_template (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  branch_id uuid,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 120),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  archived_at timestamptz,
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  CHECK ((status='active' AND archived_at IS NULL)
      OR (status='archived' AND archived_at IS NOT NULL))
);
CREATE INDEX employee_onboarding_template_scope_idx
  ON hr.employee_onboarding_template(company_id,branch_id,updated_at DESC,id)
  WHERE status='active';

-- Step rows are versioned and append-only. Updating a template adds a new
-- version; already-started onboarding instances keep their step snapshots.
CREATE TABLE hr.employee_onboarding_template_step (
  company_id uuid NOT NULL,
  template_id uuid NOT NULL,
  template_version integer NOT NULL CHECK (template_version>0),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  position integer NOT NULL CHECK (position BETWEEN 1 AND 100),
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 200),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,template_id,template_version,id),
  UNIQUE(company_id,template_id,template_version,position),
  FOREIGN KEY(company_id,template_id)
    REFERENCES hr.employee_onboarding_template(company_id,id)
);
CREATE INDEX employee_onboarding_template_step_order_idx
  ON hr.employee_onboarding_template_step(company_id,template_id,template_version,position);

CREATE TABLE hr.employee_onboarding (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  branch_id uuid,
  employee_id uuid NOT NULL,
  template_id uuid NOT NULL,
  template_version integer NOT NULL CHECK (template_version>0),
  expected_task_count integer NOT NULL CHECK (expected_task_count BETWEEN 1 AND 100),
  status text NOT NULL DEFAULT 'started'
    CHECK (status IN ('started','completed','cancelled')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,template_id)
    REFERENCES hr.employee_onboarding_template(company_id,id)
);
CREATE UNIQUE INDEX employee_onboarding_one_started_per_employee_idx
  ON hr.employee_onboarding(company_id,employee_id)
  WHERE status='started';
CREATE INDEX employee_onboarding_employee_idx
  ON hr.employee_onboarding(company_id,employee_id,created_at DESC,id);

CREATE TABLE hr.employee_onboarding_task (
  company_id uuid NOT NULL,
  onboarding_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  template_id uuid NOT NULL,
  template_version integer NOT NULL CHECK (template_version>0),
  template_step_id uuid NOT NULL,
  position integer NOT NULL CHECK (position BETWEEN 1 AND 100),
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 200),
  responsible_employee_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','in_progress','completed','cancelled')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,onboarding_id,id),
  UNIQUE(company_id,onboarding_id,position),
  FOREIGN KEY(company_id,onboarding_id)
    REFERENCES hr.employee_onboarding(company_id,id),
  FOREIGN KEY(company_id,template_id,template_version,template_step_id)
    REFERENCES hr.employee_onboarding_template_step(
      company_id,template_id,template_version,id),
  FOREIGN KEY(company_id,responsible_employee_id)
    REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_onboarding_task_assignee_idx
  ON hr.employee_onboarding_task(company_id,responsible_employee_id,status,created_at DESC);

CREATE TABLE hr.employee_onboarding_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  onboarding_id uuid NOT NULL,
  task_id uuid,
  event_type text NOT NULL CHECK (event_type IN
    ('started','task_assigned','status_changed','task_status_changed')),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  version integer NOT NULL CHECK (version>0),
  details jsonb NOT NULL DEFAULT '{}'::jsonb
    CHECK (jsonb_typeof(details)='object'),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,onboarding_id)
    REFERENCES hr.employee_onboarding(company_id,id),
  FOREIGN KEY(company_id,onboarding_id,task_id)
    REFERENCES hr.employee_onboarding_task(company_id,onboarding_id,id)
);
CREATE INDEX employee_onboarding_event_timeline_idx
  ON hr.employee_onboarding_event(company_id,onboarding_id,occurred_at,id);
CREATE UNIQUE INDEX employee_onboarding_one_started_event_idx
  ON hr.employee_onboarding_event(company_id,onboarding_id,version)
  WHERE event_type='started';
CREATE UNIQUE INDEX employee_onboarding_one_assignment_event_idx
  ON hr.employee_onboarding_event(company_id,onboarding_id,task_id)
  WHERE event_type='task_assigned';

COMMENT ON COLUMN hr.employee_onboarding.status IS
  'T093 creates started instances only; T094 owns guarded progress and completion transitions.';
COMMENT ON COLUMN hr.employee_onboarding_task.status IS
  'Tasks start pending; T094 owns guarded progress and completion transitions.';

ALTER TABLE hr.employee_onboarding_template ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding_template FORCE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding_template_step ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding_template_step FORCE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding FORCE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding_task ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding_task FORCE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding_event FORCE ROW LEVEL SECURITY;

CREATE POLICY employee_onboarding_template_read
  ON hr.employee_onboarding_template FOR SELECT USING (
    (branch_id IS NULL AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL AND
      hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')));
CREATE POLICY employee_onboarding_template_insert
  ON hr.employee_onboarding_template FOR INSERT WITH CHECK (
    created_by=hr.actor_id() AND updated_by=hr.actor_id() AND version=1
    AND status='active' AND archived_at IS NULL
    AND ((branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
          AND hr.can_access(company_id,'employee.read_sensitive'))
      OR (branch_id IS NOT NULL
        AND hr.can_access_branch(company_id,branch_id,'employee.manage')
        AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))));
CREATE POLICY employee_onboarding_template_update
  ON hr.employee_onboarding_template FOR UPDATE USING (
    (branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')))
  WITH CHECK (
    updated_by=hr.actor_id()
    AND ((branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
          AND hr.can_access(company_id,'employee.read_sensitive'))
      OR (branch_id IS NOT NULL
        AND hr.can_access_branch(company_id,branch_id,'employee.manage')
        AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))));

CREATE POLICY employee_onboarding_template_step_read
  ON hr.employee_onboarding_template_step FOR SELECT USING (
    EXISTS (SELECT 1 FROM hr.employee_onboarding_template t
      WHERE t.company_id=employee_onboarding_template_step.company_id
        AND t.id=employee_onboarding_template_step.template_id));
CREATE POLICY employee_onboarding_template_step_insert
  ON hr.employee_onboarding_template_step FOR INSERT WITH CHECK (
    created_by=hr.actor_id() AND EXISTS (
      SELECT 1 FROM hr.employee_onboarding_template t
      WHERE t.company_id=employee_onboarding_template_step.company_id
        AND t.id=employee_onboarding_template_step.template_id
        AND t.version=employee_onboarding_template_step.template_version
        AND t.status='active'
        AND ((t.branch_id IS NULL
              AND hr.can_access(t.company_id,'employee.manage')
              AND hr.can_access(t.company_id,'employee.read_sensitive'))
          OR (t.branch_id IS NOT NULL
              AND hr.can_access_branch(t.company_id,t.branch_id,'employee.manage')
              AND hr.can_access_branch(t.company_id,t.branch_id,'employee.read_sensitive')))));

CREATE POLICY employee_onboarding_read
  ON hr.employee_onboarding FOR SELECT USING (
    (branch_id IS NULL AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')));
CREATE POLICY employee_onboarding_insert
  ON hr.employee_onboarding FOR INSERT WITH CHECK (
    created_by=hr.actor_id() AND version=1 AND status='started'
    AND ((branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
          AND hr.can_access(company_id,'employee.read_sensitive'))
      OR (branch_id IS NOT NULL
        AND hr.can_access_branch(company_id,branch_id,'employee.manage')
        AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))));

CREATE POLICY employee_onboarding_task_read
  ON hr.employee_onboarding_task FOR SELECT USING (
    EXISTS (SELECT 1 FROM hr.employee_onboarding o
      WHERE o.company_id=employee_onboarding_task.company_id
        AND o.id=employee_onboarding_task.onboarding_id));
CREATE POLICY employee_onboarding_task_insert
  ON hr.employee_onboarding_task FOR INSERT WITH CHECK (
    created_by=hr.actor_id() AND version=1 AND status='pending'
    AND EXISTS (SELECT 1 FROM hr.employee_onboarding o
      WHERE o.company_id=employee_onboarding_task.company_id
        AND o.id=employee_onboarding_task.onboarding_id
        AND ((o.branch_id IS NULL
              AND hr.can_access(o.company_id,'employee.manage')
              AND hr.can_access(o.company_id,'employee.read_sensitive'))
          OR (o.branch_id IS NOT NULL
              AND hr.can_access_branch(o.company_id,o.branch_id,'employee.manage')
              AND hr.can_access_branch(o.company_id,o.branch_id,'employee.read_sensitive')))));

CREATE POLICY employee_onboarding_event_read
  ON hr.employee_onboarding_event FOR SELECT USING (
    EXISTS (SELECT 1 FROM hr.employee_onboarding o
      WHERE o.company_id=employee_onboarding_event.company_id
        AND o.id=employee_onboarding_event.onboarding_id));
CREATE POLICY employee_onboarding_event_insert
  ON hr.employee_onboarding_event FOR INSERT WITH CHECK (
    actor_id=hr.actor_id() AND EXISTS (SELECT 1 FROM hr.employee_onboarding o
      WHERE o.company_id=employee_onboarding_event.company_id
        AND o.id=employee_onboarding_event.onboarding_id
        AND ((o.branch_id IS NULL
              AND hr.can_access(o.company_id,'employee.manage')
              AND hr.can_access(o.company_id,'employee.read_sensitive'))
          OR (o.branch_id IS NOT NULL
              AND hr.can_access_branch(o.company_id,o.branch_id,'employee.manage')
              AND hr.can_access_branch(o.company_id,o.branch_id,'employee.read_sensitive')))));

CREATE FUNCTION hr.guard_employee_onboarding_template()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE branch_archived timestamptz;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NEW.updated_by IS DISTINCT FROM hr.actor_id()
      OR NEW.version<>1 OR NEW.status<>'active' OR NEW.archived_at IS NOT NULL THEN
      RAISE EXCEPTION 'invalid onboarding template create' USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.id IS DISTINCT FROM OLD.id
      OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
      OR NEW.created_by IS DISTINCT FROM OLD.created_by
      OR NEW.created_at IS DISTINCT FROM OLD.created_at
      OR NEW.version<>OLD.version+1
      OR NEW.updated_by IS DISTINCT FROM hr.actor_id()
      OR OLD.status<>'active'
      OR NEW.status NOT IN ('active','archived')
      OR (NEW.status='active' AND NEW.archived_at IS NOT NULL)
      OR (NEW.status='archived' AND NEW.archived_at IS NULL) THEN
      RAISE EXCEPTION 'invalid onboarding template update' USING ERRCODE='P0409';
    END IF;
    NEW.updated_at:=now();
  END IF;
  IF NEW.branch_id IS NOT NULL THEN
    SELECT archived_at INTO branch_archived FROM hr.branch
      WHERE company_id=NEW.company_id AND id=NEW.branch_id FOR SHARE;
    IF NOT FOUND OR branch_archived IS NOT NULL THEN
      RAISE EXCEPTION 'onboarding branch unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_onboarding_template() FROM PUBLIC;
CREATE TRIGGER employee_onboarding_template_guard
  BEFORE INSERT OR UPDATE ON hr.employee_onboarding_template
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_onboarding_template();

CREATE FUNCTION hr.guard_employee_onboarding_template_step()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE current_version integer; template_status text;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'onboarding template steps are append-only' USING ERRCODE='42501';
  END IF;
  SELECT version,status INTO current_version,template_status
    FROM hr.employee_onboarding_template
    WHERE company_id=NEW.company_id AND id=NEW.template_id FOR SHARE;
  IF NOT FOUND OR current_version<>NEW.template_version
    OR template_status<>'active' OR NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'onboarding template step revision mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_onboarding_template_step() FROM PUBLIC;
CREATE TRIGGER employee_onboarding_template_step_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_onboarding_template_step
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_onboarding_template_step();

CREATE FUNCTION hr.guard_employee_onboarding_start()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE employee_branch uuid; employee_status text; employee_archived timestamptz;
        template_branch uuid; template_status text; template_version integer;
BEGIN
  IF TG_OP<>'INSERT' OR NEW.created_by IS DISTINCT FROM hr.actor_id()
    OR NEW.version<>1 OR NEW.status<>'started'
    OR NEW.expected_task_count NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'invalid onboarding start' USING ERRCODE='P0409';
  END IF;
  SELECT branch_id,status,archived_at INTO employee_branch,employee_status,employee_archived
    FROM hr.employee WHERE company_id=NEW.company_id AND id=NEW.employee_id FOR SHARE;
  IF NOT FOUND OR employee_status<>'active' OR employee_archived IS NOT NULL
    OR employee_branch IS DISTINCT FROM NEW.branch_id THEN
    RAISE EXCEPTION 'onboarding employee unavailable' USING ERRCODE='P0409';
  END IF;
  SELECT branch_id,status,version INTO template_branch,template_status,template_version
    FROM hr.employee_onboarding_template
    WHERE company_id=NEW.company_id AND id=NEW.template_id FOR SHARE;
  IF NOT FOUND OR template_status<>'active'
    OR template_version<>NEW.template_version
    OR (template_branch IS NOT NULL AND template_branch IS DISTINCT FROM employee_branch) THEN
    RAISE EXCEPTION 'onboarding template unavailable' USING ERRCODE='P0409';
  END IF;
  IF (SELECT count(*) FROM hr.employee_onboarding_template_step s
      WHERE s.company_id=NEW.company_id AND s.template_id=NEW.template_id
        AND s.template_version=NEW.template_version)<>NEW.expected_task_count THEN
    RAISE EXCEPTION 'onboarding template step count mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_onboarding_start() FROM PUBLIC;
CREATE TRIGGER employee_onboarding_start_guard
  BEFORE INSERT OR UPDATE ON hr.employee_onboarding
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_onboarding_start();

CREATE FUNCTION hr.record_employee_onboarding_started()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  INSERT INTO hr.employee_onboarding_event(
    company_id,onboarding_id,event_type,actor_id,version,details)
  VALUES(NEW.company_id,NEW.id,'started',hr.actor_id(),NEW.version,
    jsonb_build_object('template_id',NEW.template_id,
      'template_version',NEW.template_version));
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.record_employee_onboarding_started() FROM PUBLIC;
CREATE TRIGGER employee_onboarding_started_event
  AFTER INSERT ON hr.employee_onboarding
  FOR EACH ROW EXECUTE FUNCTION hr.record_employee_onboarding_started();

CREATE FUNCTION hr.employee_onboarding_start_complete()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE expected_steps bigint; actual_tasks bigint; start_events bigint;
        assignment_events bigint;
BEGIN
  SELECT count(*) INTO expected_steps
    FROM hr.employee_onboarding_template_step s
    WHERE s.company_id=NEW.company_id AND s.template_id=NEW.template_id
      AND s.template_version=NEW.template_version;
  SELECT count(*) INTO actual_tasks
    FROM hr.employee_onboarding_task t
    WHERE t.company_id=NEW.company_id AND t.onboarding_id=NEW.id;
  SELECT count(*) INTO start_events
    FROM hr.employee_onboarding_event e
    WHERE e.company_id=NEW.company_id AND e.onboarding_id=NEW.id
      AND e.event_type='started' AND e.version=NEW.version;
  SELECT count(*) INTO assignment_events
    FROM hr.employee_onboarding_event e
    WHERE e.company_id=NEW.company_id AND e.onboarding_id=NEW.id
      AND e.event_type='task_assigned';
  IF expected_steps<>NEW.expected_task_count
    OR actual_tasks<>NEW.expected_task_count
    OR start_events<>1 OR assignment_events<>NEW.expected_task_count THEN
    RAISE EXCEPTION 'onboarding start is incomplete' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.employee_onboarding_start_complete() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_onboarding_start_complete_guard
  AFTER INSERT ON hr.employee_onboarding
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.employee_onboarding_start_complete();

CREATE FUNCTION hr.guard_employee_onboarding_task()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE target_branch uuid; target_employee uuid; onboarding_status text;
        assignee_branch uuid; assignee_status text; assignee_archived timestamptz;
        step_title text; step_position integer; step_template uuid; step_version integer;
BEGIN
  IF TG_OP<>'INSERT' OR NEW.created_by IS DISTINCT FROM hr.actor_id()
    OR NEW.version<>1 OR NEW.status<>'pending' THEN
    RAISE EXCEPTION 'invalid onboarding task create' USING ERRCODE='P0409';
  END IF;
  SELECT branch_id,employee_id,template_id,template_version,status
    INTO target_branch,target_employee,step_template,step_version,onboarding_status
    FROM hr.employee_onboarding
    WHERE company_id=NEW.company_id AND id=NEW.onboarding_id FOR SHARE;
  IF NOT FOUND OR onboarding_status<>'started'
    OR step_template IS DISTINCT FROM NEW.template_id
    OR step_version<>NEW.template_version THEN
    RAISE EXCEPTION 'onboarding task parent mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT branch_id,status,archived_at INTO assignee_branch,assignee_status,assignee_archived
    FROM hr.employee WHERE company_id=NEW.company_id
      AND id=NEW.responsible_employee_id FOR SHARE;
  IF NOT FOUND OR assignee_status<>'active' OR assignee_archived IS NOT NULL
    OR assignee_branch IS DISTINCT FROM target_branch THEN
    RAISE EXCEPTION 'onboarding assignee unavailable' USING ERRCODE='P0409';
  END IF;
  SELECT title,position INTO step_title,step_position
    FROM hr.employee_onboarding_template_step
    WHERE company_id=NEW.company_id AND template_id=NEW.template_id
      AND template_version=NEW.template_version AND id=NEW.template_step_id FOR SHARE;
  IF NOT FOUND OR step_title IS DISTINCT FROM NEW.title
    OR step_position<>NEW.position THEN
    RAISE EXCEPTION 'onboarding task snapshot mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_onboarding_task() FROM PUBLIC;
CREATE TRIGGER employee_onboarding_task_guard
  BEFORE INSERT OR UPDATE ON hr.employee_onboarding_task
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_onboarding_task();

CREATE FUNCTION hr.record_employee_onboarding_task_assigned()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  INSERT INTO hr.employee_onboarding_event(
    company_id,onboarding_id,task_id,event_type,actor_id,version,details)
  VALUES(NEW.company_id,NEW.onboarding_id,NEW.id,'task_assigned',hr.actor_id(),
    NEW.version,jsonb_build_object(
      'responsible_employee_id',NEW.responsible_employee_id,
      'template_step_id',NEW.template_step_id));
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.record_employee_onboarding_task_assigned() FROM PUBLIC;
CREATE TRIGGER employee_onboarding_task_assigned_event
  AFTER INSERT ON hr.employee_onboarding_task
  FOR EACH ROW EXECUTE FUNCTION hr.record_employee_onboarding_task_assigned();

CREATE FUNCTION hr.guard_employee_onboarding_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE task_status text; task_assignee uuid;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'onboarding events are append-only' USING ERRCODE='42501';
  END IF;
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'onboarding event actor mismatch' USING ERRCODE='42501';
  END IF;
  IF NEW.event_type='started' THEN
    IF NEW.task_id IS NOT NULL OR NEW.version<>1 THEN
      RAISE EXCEPTION 'invalid onboarding start event' USING ERRCODE='P0409';
    END IF;
  ELSIF NEW.event_type='task_assigned' THEN
    IF NEW.task_id IS NULL OR NEW.version<>1 THEN
      RAISE EXCEPTION 'invalid onboarding assignment event' USING ERRCODE='P0409';
    END IF;
    SELECT status,responsible_employee_id INTO task_status,task_assignee
      FROM hr.employee_onboarding_task
      WHERE company_id=NEW.company_id AND onboarding_id=NEW.onboarding_id
        AND id=NEW.task_id FOR SHARE;
    IF NOT FOUND OR task_status<>'pending'
      OR NEW.details->>'responsible_employee_id' IS DISTINCT FROM task_assignee::text THEN
      RAISE EXCEPTION 'onboarding task assignment event mismatch' USING ERRCODE='P0409';
    END IF;
  ELSE
    -- T094 adds guarded status-event writers with its transition handlers.
    RAISE EXCEPTION 'onboarding status events are not writable in T093'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_onboarding_event() FROM PUBLIC;
CREATE TRIGGER employee_onboarding_event_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_onboarding_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_onboarding_event();

REVOKE UPDATE,DELETE ON hr.employee_onboarding_template_step,
  hr.employee_onboarding_event FROM PUBLIC;
REVOKE DELETE ON hr.employee_onboarding_template,
  hr.employee_onboarding,hr.employee_onboarding_task FROM PUBLIC;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_onboarding_template TO hrpro_api';
    EXECUTE 'GRANT UPDATE(name,status,version,updated_by,updated_at,archived_at) ON hr.employee_onboarding_template TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_onboarding_template_step,hr.employee_onboarding,hr.employee_onboarding_task TO hrpro_api';
    EXECUTE 'GRANT SELECT ON hr.employee_onboarding_event TO hrpro_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.employee_onboarding_event_id_seq TO hrpro_api';
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE ON hr.employee_onboarding_event FROM hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_onboarding_template_step FROM hrpro_api';
    EXECUTE 'REVOKE DELETE ON hr.employee_onboarding_template,hr.employee_onboarding,hr.employee_onboarding_task FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_onboarding_template TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(name,status,version,updated_by,updated_at,archived_at) ON hr.employee_onboarding_template TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_onboarding_template_step,hr.employee_onboarding,hr.employee_onboarding_task TO hr_dev_api';
    EXECUTE 'GRANT SELECT ON hr.employee_onboarding_event TO hr_dev_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.employee_onboarding_event_id_seq TO hr_dev_api';
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE ON hr.employee_onboarding_event FROM hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_onboarding_template_step FROM hr_dev_api';
    EXECUTE 'REVOKE DELETE ON hr.employee_onboarding_template,hr.employee_onboarding,hr.employee_onboarding_task FROM hr_dev_api';
  END IF;
END
$$;
