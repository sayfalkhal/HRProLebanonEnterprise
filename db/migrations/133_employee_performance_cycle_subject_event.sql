-- An immutable assignment must have an event at the same cycle version.
-- API mutations already append both in one transaction; enforce that invariant
-- for direct runtime/dev DML as well.
CREATE FUNCTION hr.require_employee_performance_cycle_subject_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,hr
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM hr.employee_performance_cycle_event e
    WHERE e.company_id=NEW.company_id
      AND e.cycle_id=NEW.cycle_id
      AND e.scope_branch_id IS NOT DISTINCT FROM NEW.scope_branch_id
      AND e.version=NEW.assignment_version
      AND e.action='subject_assigned'
      AND e.subject_id=NEW.id
      AND e.actor_id=NEW.assigned_by
  ) THEN
    RAISE EXCEPTION 'performance cycle subject assignment event missing'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.require_employee_performance_cycle_subject_event()
  FROM PUBLIC;

CREATE CONSTRAINT TRIGGER employee_performance_cycle_subject_event_required
  AFTER INSERT ON hr.employee_performance_cycle_subject
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION hr.require_employee_performance_cycle_subject_event();
