-- T094 adds guarded, explicit onboarding task progress and completion.
-- Historical templates, starts, assignments, and events are left untouched.

-- Updates are limited to the state/version/timestamp columns below.  The
-- original INSERT invariants from migration 173 remain in these replacements.
CREATE OR REPLACE FUNCTION hr.guard_employee_onboarding_start()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE employee_branch uuid; employee_status text; employee_archived timestamptz;
        template_branch uuid; template_status text; template_version integer;
        expected_tasks bigint; completed_tasks bigint;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.created_by IS DISTINCT FROM hr.actor_id()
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
  END IF;

  IF TG_OP<>'UPDATE'
    OR NEW.company_id IS DISTINCT FROM OLD.company_id
    OR NEW.id IS DISTINCT FROM OLD.id
    OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
    OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
    OR NEW.template_id IS DISTINCT FROM OLD.template_id
    OR NEW.template_version IS DISTINCT FROM OLD.template_version
    OR NEW.expected_task_count IS DISTINCT FROM OLD.expected_task_count
    OR NEW.created_by IS DISTINCT FROM OLD.created_by
    OR NEW.created_at IS DISTINCT FROM OLD.created_at
    OR OLD.status<>'started' OR NEW.status<>'completed'
    OR NEW.version<>OLD.version+1 OR NEW.updated_at IS NULL
    OR NEW.version>2147483647 THEN
    RAISE EXCEPTION 'invalid onboarding completion update' USING ERRCODE='P0409';
  END IF;
  SELECT count(*),count(*) FILTER (WHERE status='completed')
    INTO expected_tasks,completed_tasks
    FROM hr.employee_onboarding_task
    WHERE company_id=NEW.company_id AND onboarding_id=NEW.id;
  IF expected_tasks<>NEW.expected_task_count
    OR completed_tasks<>NEW.expected_task_count THEN
    RAISE EXCEPTION 'onboarding tasks are not complete' USING ERRCODE='P0409';
  END IF;
  NEW.updated_at:=now();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_onboarding_start() FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.guard_employee_onboarding_task()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE target_branch uuid; target_employee uuid; onboarding_status text;
        assignee_branch uuid; assignee_status text; assignee_archived timestamptz;
        step_title text; step_position integer; step_template uuid; step_version integer;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.created_by IS DISTINCT FROM hr.actor_id()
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
  END IF;

  IF TG_OP<>'UPDATE'
    OR NEW.company_id IS DISTINCT FROM OLD.company_id
    OR NEW.onboarding_id IS DISTINCT FROM OLD.onboarding_id
    OR NEW.id IS DISTINCT FROM OLD.id
    OR NEW.template_id IS DISTINCT FROM OLD.template_id
    OR NEW.template_version IS DISTINCT FROM OLD.template_version
    OR NEW.template_step_id IS DISTINCT FROM OLD.template_step_id
    OR NEW.position IS DISTINCT FROM OLD.position
    OR NEW.title IS DISTINCT FROM OLD.title
    OR NEW.responsible_employee_id IS DISTINCT FROM OLD.responsible_employee_id
    OR NEW.created_by IS DISTINCT FROM OLD.created_by
    OR NEW.created_at IS DISTINCT FROM OLD.created_at
    OR NEW.version<>OLD.version+1 OR NEW.version>2147483647
    OR NOT ((OLD.status='pending' AND NEW.status='in_progress')
      OR (OLD.status='in_progress' AND NEW.status='completed')) THEN
    RAISE EXCEPTION 'invalid onboarding task transition' USING ERRCODE='P0409';
  END IF;
  -- The service takes the parent lock before it locks a task. This trigger
  -- deliberately uses a non-locking read: an UPDATE already holds the task
  -- row lock here, so taking the parent lock would invert that order and risk
  -- deadlock with explicit process completion. The parent completion guard
  -- independently checks the complete expected task set before closing.
  SELECT status INTO onboarding_status
    FROM hr.employee_onboarding
    WHERE company_id=NEW.company_id AND id=NEW.onboarding_id;
  IF NOT FOUND OR onboarding_status<>'started' THEN
    RAISE EXCEPTION 'onboarding is not active' USING ERRCODE='P0409';
  END IF;
  NEW.updated_at:=now();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_onboarding_task() FROM PUBLIC;

-- Rows are the source of truth; transition events are inserted by database
-- triggers so a status write cannot omit or forge its audit record.
CREATE OR REPLACE FUNCTION hr.guard_employee_onboarding_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE task_status text; task_version integer; parent_status text;
        parent_version integer; task_assignee text;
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
    SELECT status,responsible_employee_id::text INTO task_status,task_assignee
      FROM hr.employee_onboarding_task
      WHERE company_id=NEW.company_id AND onboarding_id=NEW.onboarding_id
        AND id=NEW.task_id FOR SHARE;
    IF NOT FOUND OR task_status<>'pending'
      OR NEW.details->>'responsible_employee_id' IS DISTINCT FROM task_assignee THEN
      RAISE EXCEPTION 'onboarding task assignment event mismatch' USING ERRCODE='P0409';
    END IF;
  ELSIF NEW.event_type='task_status_changed' THEN
    IF NEW.task_id IS NULL THEN
      RAISE EXCEPTION 'invalid onboarding task status event' USING ERRCODE='P0409';
    END IF;
    SELECT status,version INTO task_status,task_version
      FROM hr.employee_onboarding_task
      WHERE company_id=NEW.company_id AND onboarding_id=NEW.onboarding_id
        AND id=NEW.task_id FOR SHARE;
    IF NOT FOUND OR task_status IS DISTINCT FROM NEW.details->>'to_status'
      OR task_version<>NEW.version
      OR NEW.details->>'expected_version'<> (NEW.version-1)::text
      OR NOT ((NEW.details->>'from_status'='pending'
          AND NEW.details->>'to_status'='in_progress')
        OR (NEW.details->>'from_status'='in_progress'
          AND NEW.details->>'to_status'='completed')) THEN
      RAISE EXCEPTION 'onboarding task status event mismatch' USING ERRCODE='P0409';
    END IF;
  ELSIF NEW.event_type='status_changed' THEN
    IF NEW.task_id IS NOT NULL THEN
      RAISE EXCEPTION 'invalid onboarding status event' USING ERRCODE='P0409';
    END IF;
    SELECT status,version INTO parent_status,parent_version
      FROM hr.employee_onboarding
      WHERE company_id=NEW.company_id AND id=NEW.onboarding_id FOR SHARE;
    IF NOT FOUND OR parent_status IS DISTINCT FROM NEW.details->>'to_status'
      OR parent_status<>'completed' OR parent_version<>NEW.version
      OR NEW.details->>'from_status'<>'started'
      OR NEW.details->>'to_status'<>'completed'
      OR NEW.details->>'expected_version'<> (NEW.version-1)::text THEN
      RAISE EXCEPTION 'onboarding completion event mismatch' USING ERRCODE='P0409';
    END IF;
  ELSE
    RAISE EXCEPTION 'unsupported onboarding event' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_onboarding_event() FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.record_employee_onboarding_task_status_changed()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  INSERT INTO hr.employee_onboarding_event(
    company_id,onboarding_id,task_id,event_type,actor_id,version,details)
  VALUES(NEW.company_id,NEW.onboarding_id,NEW.id,'task_status_changed',
    hr.actor_id(),NEW.version,jsonb_build_object(
      'from_status',OLD.status,'to_status',NEW.status,
      'expected_version',OLD.version));
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.record_employee_onboarding_task_status_changed() FROM PUBLIC;
CREATE TRIGGER employee_onboarding_task_status_event
  AFTER UPDATE OF status ON hr.employee_onboarding_task
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION hr.record_employee_onboarding_task_status_changed();

CREATE OR REPLACE FUNCTION hr.record_employee_onboarding_status_changed()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  INSERT INTO hr.employee_onboarding_event(
    company_id,onboarding_id,event_type,actor_id,version,details)
  VALUES(NEW.company_id,NEW.id,'status_changed',hr.actor_id(),NEW.version,
    jsonb_build_object('from_status',OLD.status,'to_status',NEW.status,
      'expected_version',OLD.version,'expected_task_count',NEW.expected_task_count));
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.record_employee_onboarding_status_changed() FROM PUBLIC;
CREATE TRIGGER employee_onboarding_status_event
  AFTER UPDATE OF status ON hr.employee_onboarding
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION hr.record_employee_onboarding_status_changed();

CREATE OR REPLACE FUNCTION hr.employee_onboarding_completion_complete()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE actual_tasks bigint; completed_tasks bigint; completion_events bigint;
BEGIN
  IF NEW.status<>'completed' OR OLD.status=NEW.status THEN RETURN NULL; END IF;
  SELECT count(*),count(*) FILTER (WHERE status='completed')
    INTO actual_tasks,completed_tasks
    FROM hr.employee_onboarding_task
    WHERE company_id=NEW.company_id AND onboarding_id=NEW.id;
  SELECT count(*) INTO completion_events
    FROM hr.employee_onboarding_event
    WHERE company_id=NEW.company_id AND onboarding_id=NEW.id
      AND event_type='status_changed' AND version=NEW.version;
  IF actual_tasks<>NEW.expected_task_count
    OR completed_tasks<>NEW.expected_task_count OR completion_events<>1 THEN
    RAISE EXCEPTION 'onboarding completion is incomplete' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.employee_onboarding_completion_complete() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_onboarding_completion_complete_guard
  AFTER UPDATE OF status ON hr.employee_onboarding
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.employee_onboarding_completion_complete();

CREATE UNIQUE INDEX IF NOT EXISTS employee_onboarding_one_task_status_event_idx
  ON hr.employee_onboarding_event(company_id,onboarding_id,task_id,version)
  WHERE event_type='task_status_changed';
CREATE UNIQUE INDEX IF NOT EXISTS employee_onboarding_one_status_event_idx
  ON hr.employee_onboarding_event(company_id,onboarding_id,version)
  WHERE event_type='status_changed';

ALTER TABLE hr.employee_onboarding ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding FORCE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding_task ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_onboarding_task FORCE ROW LEVEL SECURITY;

CREATE POLICY employee_onboarding_progress_update
  ON hr.employee_onboarding FOR UPDATE USING (
    (branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')))
  WITH CHECK (
    (branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')));

CREATE POLICY employee_onboarding_task_progress_update
  ON hr.employee_onboarding_task FOR UPDATE USING (
    EXISTS (SELECT 1 FROM hr.employee_onboarding o
      WHERE o.company_id=employee_onboarding_task.company_id
        AND o.id=employee_onboarding_task.onboarding_id
        AND ((o.branch_id IS NULL
              AND hr.can_access(o.company_id,'employee.manage')
              AND hr.can_access(o.company_id,'employee.read_sensitive'))
          OR (o.branch_id IS NOT NULL
              AND hr.can_access_branch(o.company_id,o.branch_id,'employee.manage')
              AND hr.can_access_branch(o.company_id,o.branch_id,'employee.read_sensitive')))))
  WITH CHECK (
    EXISTS (SELECT 1 FROM hr.employee_onboarding o
      WHERE o.company_id=employee_onboarding_task.company_id
        AND o.id=employee_onboarding_task.onboarding_id
        AND ((o.branch_id IS NULL
              AND hr.can_access(o.company_id,'employee.manage')
              AND hr.can_access(o.company_id,'employee.read_sensitive'))
          OR (o.branch_id IS NOT NULL
              AND hr.can_access_branch(o.company_id,o.branch_id,'employee.manage')
              AND hr.can_access_branch(o.company_id,o.branch_id,'employee.read_sensitive')))));

REVOKE UPDATE ON hr.employee_onboarding,hr.employee_onboarding_task FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'REVOKE UPDATE ON hr.employee_onboarding,hr.employee_onboarding_task FROM hrpro_api';
    EXECUTE 'GRANT UPDATE(status,version,updated_at) ON hr.employee_onboarding TO hrpro_api';
    EXECUTE 'GRANT UPDATE(status,version,updated_at) ON hr.employee_onboarding_task TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'REVOKE UPDATE ON hr.employee_onboarding,hr.employee_onboarding_task FROM hr_dev_api';
    EXECUTE 'GRANT UPDATE(status,version,updated_at) ON hr.employee_onboarding TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(status,version,updated_at) ON hr.employee_onboarding_task TO hr_dev_api';
  END IF;
END
$$;
