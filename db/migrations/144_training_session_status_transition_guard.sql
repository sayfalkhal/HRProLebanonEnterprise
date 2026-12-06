-- Make direct database writes follow the same session lifecycle accepted by
-- the API, protecting registration and result history from terminal reopen.
CREATE FUNCTION hr.guard_training_session_status_transition()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.status NOT IN ('draft','scheduled') THEN
      RAISE EXCEPTION 'training session create status is invalid'
        USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.status=OLD.status THEN
    RETURN NEW;
  END IF;

  IF (OLD.status='draft' AND NEW.status IN ('scheduled','cancelled'))
    OR (OLD.status='scheduled' AND NEW.status IN ('cancelled','completed')) THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'invalid training session status transition'
    USING ERRCODE='P0409';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_session_status_transition() FROM PUBLIC;

-- Name sorts after the existing session version and capacity guards; this
-- validates the final status without changing their lock or capacity order.
CREATE TRIGGER training_session_zz_status_transition_guard
  BEFORE INSERT OR UPDATE OF status ON hr.training_session
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_session_status_transition();
