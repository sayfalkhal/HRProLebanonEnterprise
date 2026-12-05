-- F44: goal targets, owners, and participants must be active employees.
-- Keep these checks additive; migration119 is already applied.

CREATE OR REPLACE FUNCTION hr.employee_goal_employee_scope(
  p_company_id uuid,p_employee_id uuid,p_permission text
) RETURNS TABLE(branch_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT e.branch_id FROM hr.employee e
  WHERE p_permission IN ('employee.manage','employee.read_sensitive')
    AND e.company_id=p_company_id AND e.id=p_employee_id
    AND e.status='active' AND e.archived_at IS NULL
    AND hr.employee_has_access(e.company_id,e.id,p_permission)
$$;

CREATE FUNCTION hr.guard_employee_goal_active_target()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.scope_kind='employee' THEN
    PERFORM 1 FROM hr.employee e
    WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
      AND e.status='active' AND e.archived_at IS NULL
    FOR SHARE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'goal employee target unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_goal_active_target() FROM PUBLIC;
CREATE TRIGGER employee_goal_active_employee_scope_guard
  BEFORE INSERT ON hr.employee_goal
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_active_target();

CREATE FUNCTION hr.guard_employee_goal_active_revision_owner()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  -- Match API mutation order: goal first, then employee. Both locks remain
  -- held through the existing revision and participant guards.
  PERFORM 1 FROM hr.employee_goal g
  WHERE g.company_id=NEW.company_id AND g.id=NEW.goal_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'goal revision unavailable' USING ERRCODE='P0409';
  END IF;

  PERFORM 1 FROM hr.employee e
  WHERE e.company_id=NEW.company_id AND e.id=NEW.owner_employee_id
    AND e.status='active' AND e.archived_at IS NULL
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'goal owner unavailable' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_goal_active_revision_owner() FROM PUBLIC;
CREATE TRIGGER employee_goal_revision_active_owner_guard
  BEFORE INSERT ON hr.employee_goal_revision
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_active_revision_owner();

CREATE FUNCTION hr.guard_employee_goal_active_participant()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  -- Match the goal -> employee lock order used by goal revision writes.
  PERFORM 1 FROM hr.employee_goal g
  WHERE g.company_id=NEW.company_id AND g.id=NEW.goal_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'goal participant unavailable' USING ERRCODE='P0409';
  END IF;

  PERFORM 1 FROM hr.employee e
  WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
    AND e.status='active' AND e.archived_at IS NULL
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'goal participant unavailable' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_goal_active_participant() FROM PUBLIC;
CREATE TRIGGER employee_goal_participant_active_guard
  BEFORE INSERT ON hr.employee_goal_revision_participant
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_goal_active_participant();
