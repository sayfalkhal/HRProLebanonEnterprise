-- Enforce session seat capacity for direct database writes as well as API
-- mutations. Migration141's registration state guard serializes these paths
-- on the session row before this trigger counts active seats.
CREATE FUNCTION hr.guard_training_registration_capacity()
RETURNS trigger
LANGUAGE plpgsql VOLATILE
SECURITY DEFINER
SET search_path=pg_catalog,hr
AS $$
DECLARE
  seat_capacity integer;
  seat_count bigint;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.status NOT IN ('registered','confirmed') THEN
      RETURN NEW;
    END IF;
  ELSIF OLD.status IN ('registered','confirmed')
      OR NEW.status NOT IN ('registered','confirmed') THEN
    RETURN NEW;
  END IF;

  SELECT s.capacity INTO seat_capacity
  FROM hr.training_session s
  WHERE s.company_id=NEW.company_id AND s.id=NEW.session_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'training session is unavailable'
      USING ERRCODE='P0409';
  END IF;
  IF seat_capacity IS NULL THEN
    RETURN NEW;
  END IF;

  -- The preceding migration141 trigger holds the parent session FOR UPDATE,
  -- serializing every registration insert or status change that consumes a
  -- seat. This count deliberately takes no registration-row locks.
  SELECT count(*) INTO seat_count
  FROM hr.training_registration r
  WHERE r.company_id=NEW.company_id AND r.session_id=NEW.session_id
    AND r.status IN ('registered','confirmed');
  IF seat_count >= seat_capacity THEN
    RAISE EXCEPTION 'training session capacity is full'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_registration_capacity() FROM PUBLIC;

-- The session row is already locked by UPDATE when this trigger runs. Its
-- plain aggregate reads do not wait on registration rows while seat writers
-- wait to acquire the same parent lock.
CREATE TRIGGER training_registration_z_capacity_guard
  BEFORE INSERT OR UPDATE OF status ON hr.training_registration
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_registration_capacity();

CREATE FUNCTION hr.guard_training_session_capacity()
RETURNS trigger
LANGUAGE plpgsql VOLATILE
SECURITY DEFINER
SET search_path=pg_catalog,hr
AS $$
DECLARE
  seat_count bigint;
BEGIN
  IF NEW.capacity IS NULL OR NEW.capacity IS NOT DISTINCT FROM OLD.capacity
    OR (OLD.capacity IS NOT NULL AND NEW.capacity >= OLD.capacity) THEN
    RETURN NEW;
  END IF;

  SELECT count(*) INTO seat_count
  FROM hr.training_registration r
  WHERE r.company_id=NEW.company_id AND r.session_id=NEW.id
    AND r.status IN ('registered','confirmed');
  IF seat_count > NEW.capacity THEN
    RAISE EXCEPTION 'training session capacity is below active seats'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_session_capacity() FROM PUBLIC;

CREATE TRIGGER training_session_z_capacity_guard
  BEFORE UPDATE OF capacity ON hr.training_session
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_session_capacity();
