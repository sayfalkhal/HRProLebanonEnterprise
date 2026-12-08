-- Keep a completed/pending result attached to an active registration. A
-- cancellation after result creation would leave a result on a cancelled
-- enrollment and result updates do not otherwise change registration status.
CREATE FUNCTION hr.training_registration_has_result(
  p_company_id uuid,p_registration_id uuid)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  employee_id uuid;
  session_branch uuid;
BEGIN
  SELECT r.employee_id,s.branch_id INTO employee_id,session_branch
  FROM hr.training_registration r
  JOIN hr.training_session s
    ON s.company_id=r.company_id AND s.id=r.session_id
  WHERE r.company_id=p_company_id AND r.id=p_registration_id;
  IF NOT FOUND OR NOT hr.employee_has_access(
      p_company_id,employee_id,'employee.read_sensitive') THEN
    RETURN false;
  END IF;
  IF session_branch IS NULL THEN
    IF NOT hr.can_access(p_company_id,'training.enroll') THEN
      RETURN false;
    END IF;
  ELSIF NOT hr.can_access_branch(
      p_company_id,session_branch,'training.enroll') THEN
    RETURN false;
  END IF;
  RETURN EXISTS (SELECT 1 FROM hr.training_result r
    WHERE r.company_id=p_company_id AND r.registration_id=p_registration_id);
END
$$;
REVOKE ALL ON FUNCTION hr.training_registration_has_result(uuid,uuid) FROM PUBLIC;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.training_registration_has_result(uuid,uuid) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.training_registration_has_result(uuid,uuid) TO hr_dev_api';
  END IF;
END
$$;

-- This trigger runs after migration141's employee/registration/session locks
-- and migration142's capacity trigger (lexically later than prior guards).
CREATE FUNCTION hr.guard_training_registration_result_cancellation()
RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.status='cancelled'
    AND EXISTS (SELECT 1 FROM hr.training_result r
      WHERE r.company_id=NEW.company_id AND r.registration_id=NEW.id) THEN
    RAISE EXCEPTION 'registration with a training result cannot be cancelled'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_registration_result_cancellation() FROM PUBLIC;

CREATE TRIGGER training_registration_zzz_result_cancel_guard
  BEFORE UPDATE OF status ON hr.training_registration
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_registration_result_cancellation();

-- Existing result records remain readable for historical review, but a
-- cancelled registration cannot receive further attendance, follow-up, or
-- review mutations. This also keeps pre-migration inconsistent rows closed.
CREATE FUNCTION hr.guard_training_result_registration_state()
RETURNS trigger
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  registration_status text;
BEGIN
  SELECT r.status INTO registration_status
  FROM hr.training_registration r
  WHERE r.company_id=OLD.company_id AND r.id=OLD.registration_id;
  IF NOT FOUND OR registration_status NOT IN ('registered','confirmed') THEN
    RAISE EXCEPTION 'training result registration is not active'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_result_registration_state() FROM PUBLIC;

CREATE TRIGGER training_result_zzz_registration_state_guard
  BEFORE UPDATE ON hr.training_result
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_result_registration_state();
