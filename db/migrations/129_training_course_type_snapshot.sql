-- Explicit course category for legacy employee-training history compatibility.
-- Existing courses/sessions remain NULL; no historical backfill is performed.
ALTER TABLE hr.training_course
  ADD COLUMN training_type text
    CHECK (training_type IS NULL OR training_type IN ('internal','external','other'));
ALTER TABLE hr.training_session
  ADD COLUMN training_type text
    CHECK (training_type IS NULL OR training_type IN ('internal','external','other'));

CREATE FUNCTION hr.guard_training_course_type()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.training_type IS NULL OR
        NEW.training_type NOT IN ('internal','external','other') THEN
      RAISE EXCEPTION 'training course type required'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.training_type IS DISTINCT FROM OLD.training_type THEN
    IF OLD.training_type IS NOT NULL OR NEW.training_type IS NULL
        OR NEW.training_type NOT IN ('internal','external','other')
        OR NEW.version<>OLD.version+1
        OR NEW.last_changed_by IS DISTINCT FROM hr.actor_id()
        OR nullif(current_setting('hr.operation_id',true),'') IS NULL
        OR NOT hr.can_access(NEW.company_id,'training.manage')
        OR (to_jsonb(NEW)-ARRAY['training_type','version','last_changed_by',
              'last_change_kind','updated_at']) IS DISTINCT FROM
          (to_jsonb(OLD)-ARRAY['training_type','version','last_changed_by',
              'last_change_kind','updated_at'])
        OR EXISTS (SELECT 1 FROM hr.training_session s
          WHERE s.company_id=NEW.company_id AND s.course_id=NEW.id)
        OR EXISTS (SELECT 1 FROM hr.training_result r
          JOIN hr.training_session s
            ON s.company_id=r.company_id AND s.id=r.session_id
          WHERE s.company_id=NEW.company_id AND s.course_id=NEW.id) THEN
      RAISE EXCEPTION 'training course type can only be set once before sessions'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_course_type() FROM PUBLIC;
CREATE TRIGGER training_course_type_guard
  BEFORE INSERT OR UPDATE ON hr.training_course FOR EACH ROW
  EXECUTE FUNCTION hr.guard_training_course_type();

CREATE FUNCTION hr.guard_training_course_type_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.training_type IS DISTINCT FROM OLD.training_type AND
      (NOT EXISTS (SELECT 1 FROM hr.training_event e
        WHERE e.company_id=NEW.company_id AND e.course_id=NEW.id
          AND e.event_type='course_changed'
          AND e.resource_version=NEW.version AND e.actor_id=NEW.last_changed_by)
      OR NOT EXISTS (SELECT 1 FROM hr.operation_receipt o
        WHERE o.company_id=NEW.company_id AND o.user_id=NEW.last_changed_by
          AND o.operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
          AND o.permission='training.manage' AND o.response IS NOT NULL)) THEN
    RAISE EXCEPTION 'training course type update lacks operation event'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_course_type_event() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER training_course_type_event_guard
  AFTER UPDATE ON hr.training_course DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_course_type_event();

CREATE FUNCTION hr.snapshot_training_session_type()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE v_training_type text;
BEGIN
  IF TG_OP='INSERT' THEN
    SELECT c.training_type INTO v_training_type
    FROM hr.training_course c
    WHERE c.company_id=NEW.company_id AND c.id=NEW.course_id
    FOR SHARE;
    IF NOT FOUND OR v_training_type IS NULL THEN
      RAISE EXCEPTION 'training course type is not configured'
        USING ERRCODE='P0409';
    END IF;
    NEW.training_type:=v_training_type;
  ELSIF NEW.course_id IS DISTINCT FROM OLD.course_id THEN
    IF OLD.status IS DISTINCT FROM 'draft' OR NEW.status IS DISTINCT FROM 'draft'
        OR EXISTS (SELECT 1 FROM hr.training_registration r
          WHERE r.company_id=OLD.company_id AND r.session_id=OLD.id)
        OR EXISTS (SELECT 1 FROM hr.training_result r
          WHERE r.company_id=OLD.company_id AND r.session_id=OLD.id) THEN
      RAISE EXCEPTION 'training session course is no longer editable'
        USING ERRCODE='P0409';
    END IF;
    SELECT c.training_type INTO v_training_type
    FROM hr.training_course c
    WHERE c.company_id=NEW.company_id AND c.id=NEW.course_id
    FOR SHARE;
    IF NOT FOUND OR v_training_type IS NULL THEN
      RAISE EXCEPTION 'training course type is not configured'
        USING ERRCODE='P0409';
    END IF;
    NEW.training_type:=v_training_type;
  ELSIF NEW.training_type IS DISTINCT FROM OLD.training_type THEN
    RAISE EXCEPTION 'training session type snapshot is immutable'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.snapshot_training_session_type() FROM PUBLIC;
CREATE TRIGGER training_session_type_snapshot
  BEFORE INSERT OR UPDATE ON hr.training_session FOR EACH ROW
  EXECUTE FUNCTION hr.snapshot_training_session_type();
