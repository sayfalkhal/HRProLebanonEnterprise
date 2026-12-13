-- Keep registration lifecycle aligned with the parent session state.
-- The row lock serializes direct registration writes with session closure.
CREATE FUNCTION hr.guard_training_registration_session_state()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,hr
AS $$
DECLARE
  session_status text;
BEGIN
  SELECT s.status INTO session_status
  FROM hr.training_session s
  WHERE s.company_id=NEW.company_id AND s.id=NEW.session_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'training session is unavailable'
      USING ERRCODE='P0409';
  END IF;

  IF TG_OP='INSERT' THEN
    -- Detect the existing unique employee/session row with a plain MVCC read
    -- before the unique index check can wait on a concurrent row update. All
    -- creates serialize on the parent session lock above.
    IF EXISTS (SELECT 1 FROM hr.training_registration r
      WHERE r.company_id=NEW.company_id
        AND r.session_id=NEW.session_id
        AND r.employee_id=NEW.employee_id) THEN
      RAISE EXCEPTION 'employee is already registered for this session'
        USING ERRCODE='23505';
    END IF;
    IF (session_status='draft' AND NEW.status='invited')
      OR (session_status='scheduled'
        AND NEW.status IN ('invited','registered')) THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'registration is not allowed for this session state'
      USING ERRCODE='P0409';
  END IF;

  -- Cancellation remains available in every session state so operators can
  -- clean up existing invitations/seats after cancellation or completion.
  IF NEW.status='cancelled' THEN
    RETURN NEW;
  END IF;

  IF session_status='scheduled' THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'live enrollment changes require a scheduled session'
    USING ERRCODE='P0409';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_registration_session_state() FROM PUBLIC;

CREATE TRIGGER training_registration_session_state_guard
  BEFORE INSERT OR UPDATE ON hr.training_registration
  FOR EACH ROW
  EXECUTE FUNCTION hr.guard_training_registration_session_state();
