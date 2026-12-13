-- Require a matching append-only audit event for every committed result
-- version, including writes made directly through scoped database grants.
CREATE FUNCTION hr.guard_training_result_event_presence()
RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  expected_event_type text;
BEGIN
  IF NEW.session_id IS NULL THEN
    RETURN NULL;
  END IF;
  expected_event_type:=CASE NEW.last_change_kind
    WHEN 'created' THEN 'result_created'
    WHEN 'attendance' THEN 'attendance_recorded'
    WHEN 'follow_up' THEN 'follow_up_changed'
    WHEN 'review' THEN 'result_reviewed'
    ELSE NULL
  END;
  IF expected_event_type IS NULL OR NOT EXISTS (
    SELECT 1 FROM hr.training_event e
    WHERE e.company_id=NEW.company_id AND e.result_id=NEW.id
      AND e.resource_version=NEW.version
      AND e.event_type=expected_event_type
      AND e.actor_id=NEW.last_changed_by
  ) THEN
    RAISE EXCEPTION 'training result version lacks its matching audit event'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_result_event_presence() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER training_result_event_presence
  AFTER INSERT OR UPDATE ON hr.training_result
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_result_event_presence();
