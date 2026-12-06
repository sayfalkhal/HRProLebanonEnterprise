-- Require one matching append-only event for every committed catalog,
-- session, and registration version, including scoped direct DML writes.
CREATE FUNCTION hr.guard_training_catalog_event_presence()
RETURNS trigger LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  resource_company uuid := NEW.company_id;
  resource_id uuid := NEW.id;
  v_resource_version integer := NEW.version;
  resource_actor uuid := NEW.last_changed_by;
  resource_kind text := NEW.last_change_kind;
  expected_event_type text;
BEGIN
  IF TG_TABLE_NAME='training_registration' THEN
    expected_event_type:=CASE resource_kind
      WHEN 'invited' THEN 'registration_invited'
      WHEN 'created' THEN 'registration_created'
      WHEN 'changed' THEN 'registration_changed'
      ELSE NULL
    END;
  ELSE
    expected_event_type:=CASE TG_TABLE_NAME
      WHEN 'training_provider' THEN CASE resource_kind
        WHEN 'created' THEN 'provider_created'
        WHEN 'changed' THEN 'provider_changed'
      END
      WHEN 'training_instructor' THEN CASE resource_kind
        WHEN 'created' THEN 'instructor_created'
        WHEN 'changed' THEN 'instructor_changed'
      END
      WHEN 'training_course' THEN CASE resource_kind
        WHEN 'created' THEN 'course_created'
        WHEN 'changed' THEN 'course_changed'
      END
      WHEN 'training_session' THEN CASE resource_kind
        WHEN 'created' THEN 'session_created'
        WHEN 'changed' THEN 'session_changed'
      END
      ELSE NULL
    END;
  END IF;

  IF expected_event_type IS NULL OR NOT EXISTS (
    SELECT 1 FROM hr.training_event e
    WHERE e.company_id=resource_company
      AND e.resource_version=v_resource_version
      AND e.event_type=expected_event_type
      AND e.actor_id=resource_actor
      AND (
        (TG_TABLE_NAME='training_provider' AND e.provider_id=resource_id)
        OR (TG_TABLE_NAME='training_instructor' AND e.instructor_id=resource_id)
        OR (TG_TABLE_NAME='training_course' AND e.course_id=resource_id)
        OR (TG_TABLE_NAME='training_session' AND e.session_id=resource_id)
        OR (TG_TABLE_NAME='training_registration' AND e.registration_id=resource_id)
      )
  ) THEN
    RAISE EXCEPTION 'training resource version lacks its matching audit event'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_catalog_event_presence() FROM PUBLIC;

CREATE CONSTRAINT TRIGGER training_provider_event_presence
  AFTER INSERT OR UPDATE ON hr.training_provider
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_catalog_event_presence();
CREATE CONSTRAINT TRIGGER training_instructor_event_presence
  AFTER INSERT OR UPDATE ON hr.training_instructor
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_catalog_event_presence();
CREATE CONSTRAINT TRIGGER training_course_event_presence
  AFTER INSERT OR UPDATE ON hr.training_course
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_catalog_event_presence();
CREATE CONSTRAINT TRIGGER training_session_event_presence
  AFTER INSERT OR UPDATE ON hr.training_session
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_catalog_event_presence();
CREATE CONSTRAINT TRIGGER training_registration_event_presence
  AFTER INSERT OR UPDATE ON hr.training_registration
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_catalog_event_presence();
