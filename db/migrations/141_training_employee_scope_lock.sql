-- Serialize sensitive training writes against employee branch changes.
-- Lock employee -> registration -> session for inserts and API updates;
-- UPDATE RLS pins the employee before the result tuple is modified.
-- Migration117 and applied migrations remain immutable.
CREATE OR REPLACE FUNCTION hr.guard_training_result_transition()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
DECLARE
  session_branch uuid;
  registration_status text;
BEGIN
  IF TG_OP='INSERT' THEN
    PERFORM 1 FROM hr.lock_authorized_employee(
      NEW.company_id,NEW.employee_id,ARRAY['employee.read_sensitive']::text[]);
    IF NOT FOUND THEN
      RAISE EXCEPTION 'training result requires an in-scope attendance actor'
        USING ERRCODE='42501';
    END IF;
    SELECT r.status INTO registration_status
    FROM hr.training_registration r
    WHERE r.company_id=NEW.company_id AND r.id=NEW.registration_id
      AND r.session_id=NEW.session_id AND r.employee_id=NEW.employee_id
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'training result requires an in-scope attendance actor'
        USING ERRCODE='42501';
    END IF;
    SELECT s.branch_id INTO session_branch
    FROM hr.training_session s
    WHERE s.company_id=NEW.company_id AND s.id=NEW.session_id
    FOR SHARE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'training result session is unavailable'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.review_status<>'pending' OR NEW.reviewed_by IS NOT NULL
      OR NEW.reviewed_at IS NOT NULL OR NEW.created_by<>hr.actor_id()
      OR registration_status NOT IN ('registered','confirmed')
      OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.read_sensitive')
      OR NOT CASE WHEN session_branch IS NULL
        THEN hr.can_access(NEW.company_id,'training.attendance')
        ELSE hr.can_access_branch(NEW.company_id,session_branch,'training.attendance') END THEN
      RAISE EXCEPTION 'training result requires an in-scope attendance actor'
        USING ERRCODE='42501';
    END IF;
    NEW.last_changed_by:=hr.actor_id();
    NEW.last_change_kind:='created';
    RETURN NEW;
  END IF;
  PERFORM 1 FROM hr.lock_authorized_employee(
    OLD.company_id,OLD.employee_id,ARRAY['employee.read_sensitive']::text[]);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'training result employee is outside sensitive scope'
      USING ERRCODE='42501';
  END IF;
  PERFORM 1 FROM hr.training_registration r
    WHERE r.company_id=OLD.company_id AND r.id=OLD.registration_id
      AND r.session_id=OLD.session_id AND r.employee_id=OLD.employee_id
    FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'training result registration is unavailable'
      USING ERRCODE='P0409';
  END IF;
  SELECT s.branch_id INTO session_branch FROM hr.training_session s
    WHERE s.company_id=OLD.company_id AND s.id=OLD.session_id
    FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'training result session is unavailable'
      USING ERRCODE='P0409';
  END IF;
  NEW.last_changed_by:=hr.actor_id();
  NEW.updated_at:=now();
  IF OLD.review_status<>'pending' OR NEW.version<>OLD.version+1 THEN
    RAISE EXCEPTION 'training result is already reviewed or has a stale version'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.review_status<>OLD.review_status THEN
    NEW.last_change_kind:='review';
    NEW.reviewed_at:=clock_timestamp();
    IF NEW.review_status NOT IN ('approved','rejected')
      OR NEW.reviewed_by<>hr.actor_id()
      OR NEW.reviewed_by IS NOT DISTINCT FROM OLD.created_by
      OR NEW.reviewed_by IS NOT DISTINCT FROM OLD.last_changed_by
      OR NEW.reviewed_at IS NULL
      OR to_jsonb(NEW)-ARRAY['review_status','reviewed_by','reviewed_at','version','updated_at',
          'last_changed_by','last_change_kind']
        IS DISTINCT FROM
         to_jsonb(OLD)-ARRAY['review_status','reviewed_by','reviewed_at','version','updated_at',
          'last_changed_by','last_change_kind'] THEN
      RAISE EXCEPTION 'invalid training result review transition'
        USING ERRCODE='42501';
    END IF;
    IF NOT hr.employee_has_access(OLD.company_id,OLD.employee_id,'employee.read_sensitive')
      OR NOT CASE WHEN session_branch IS NULL
        THEN hr.can_access(OLD.company_id,'training.review')
        ELSE hr.can_access_branch(OLD.company_id,session_branch,'training.review') END THEN
      RAISE EXCEPTION 'training result reviewer is outside scope' USING ERRCODE='42501';
    END IF;
  ELSE
    IF NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
      OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
      OR NOT hr.employee_has_access(OLD.company_id,OLD.employee_id,'employee.read_sensitive')
      OR NOT CASE WHEN session_branch IS NULL
        THEN hr.can_access(OLD.company_id,'training.attendance')
        ELSE hr.can_access_branch(OLD.company_id,session_branch,'training.attendance') END
      OR to_jsonb(NEW)-ARRAY['attendance_status','completion_status','result_ciphertext',
          'certificate_document_id','certificate_expires_on','follow_up_ciphertext',
          'follow_up_due_on','follow_up_status','version','updated_at',
          'last_changed_by','last_change_kind']
        IS DISTINCT FROM
         to_jsonb(OLD)-ARRAY['attendance_status','completion_status','result_ciphertext',
          'certificate_document_id','certificate_expires_on','follow_up_ciphertext',
          'follow_up_due_on','follow_up_status','version','updated_at',
          'last_changed_by','last_change_kind'] THEN
      RAISE EXCEPTION 'invalid training result edit' USING ERRCODE='42501';
    END IF;
    IF ROW(NEW.attendance_status,NEW.completion_status,NEW.result_ciphertext,
        NEW.certificate_document_id,NEW.certificate_expires_on)
      IS DISTINCT FROM ROW(OLD.attendance_status,OLD.completion_status,
        OLD.result_ciphertext,OLD.certificate_document_id,OLD.certificate_expires_on)
      AND ROW(NEW.follow_up_ciphertext,NEW.follow_up_due_on,NEW.follow_up_status)
        IS NOT DISTINCT FROM ROW(OLD.follow_up_ciphertext,OLD.follow_up_due_on,OLD.follow_up_status) THEN
      NEW.last_change_kind:='attendance';
    ELSIF ROW(NEW.follow_up_ciphertext,NEW.follow_up_due_on,NEW.follow_up_status)
      IS DISTINCT FROM ROW(OLD.follow_up_ciphertext,OLD.follow_up_due_on,OLD.follow_up_status)
      AND ROW(NEW.attendance_status,NEW.completion_status,NEW.result_ciphertext,
        NEW.certificate_document_id,NEW.certificate_expires_on)
        IS NOT DISTINCT FROM ROW(OLD.attendance_status,OLD.completion_status,
          OLD.result_ciphertext,OLD.certificate_document_id,OLD.certificate_expires_on) THEN
      NEW.last_change_kind:='follow_up';
    ELSE
      RAISE EXCEPTION 'training result update must change one authorized result area'
        USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_result_transition() FROM PUBLIC;

-- Direct registration INSERTs take the same employee -> session order as the
-- API; UPDATE RLS takes the employee lock before the registration tuple lock.
CREATE OR REPLACE FUNCTION hr.guard_training_registration_session_state()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,hr
AS $$
DECLARE
  session_status text;
BEGIN
  IF TG_OP='UPDATE' AND (
      NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.id IS DISTINCT FROM OLD.id
      OR NEW.session_id IS DISTINCT FROM OLD.session_id
      OR NEW.employee_id IS DISTINCT FROM OLD.employee_id) THEN
    RAISE EXCEPTION 'training registration identity is immutable'
      USING ERRCODE='P0409';
  END IF;

  PERFORM 1 FROM hr.lock_authorized_employee(
    NEW.company_id,NEW.employee_id,ARRAY['employee.read_sensitive']::text[]);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'training registration employee is outside sensitive scope'
      USING ERRCODE='42501';
  END IF;

  SELECT s.status INTO session_status
  FROM hr.training_session s
  WHERE s.company_id=NEW.company_id AND s.id=NEW.session_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'training session is unavailable'
      USING ERRCODE='P0409';
  END IF;

  IF TG_OP='INSERT' THEN
    -- Detect duplicates after serializing on the session, before the unique
    -- index check can wait on a concurrent registration insert.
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

-- The result UPDATE USING policy runs this before locking the result row, so
-- direct UPDATEs take employee -> registration -> session -> result order.
CREATE FUNCTION hr.lock_training_result_scope(
  p_company_id uuid,p_employee_id uuid,p_registration_id uuid,p_session_id uuid
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  session_branch uuid;
BEGIN
  PERFORM 1 FROM hr.lock_authorized_employee(
    p_company_id,p_employee_id,ARRAY['employee.read_sensitive']::text[]);
  IF NOT FOUND THEN RETURN false; END IF;

  PERFORM 1 FROM hr.training_registration r
    WHERE r.company_id=p_company_id AND r.id=p_registration_id
      AND r.employee_id=p_employee_id AND r.session_id=p_session_id
    FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;

  SELECT s.branch_id INTO session_branch FROM hr.training_session s
    WHERE s.company_id=p_company_id AND s.id=p_session_id
    FOR SHARE;
  IF NOT FOUND THEN RETURN false; END IF;

  IF session_branch IS NULL THEN
    RETURN hr.can_access(p_company_id,'training.attendance')
      OR hr.can_access(p_company_id,'training.review');
  END IF;
  RETURN hr.can_access_branch(p_company_id,session_branch,'training.attendance')
    OR hr.can_access_branch(p_company_id,session_branch,'training.review');
END
$$;
REVOKE ALL ON FUNCTION hr.lock_training_result_scope(uuid,uuid,uuid,uuid) FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.lock_training_result_scope(uuid,uuid,uuid,uuid) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.lock_training_result_scope(uuid,uuid,uuid,uuid) TO hr_dev_api';
  END IF;
END
$$;

-- Acquire the mutable employee-scope lock during UPDATE policy evaluation,
-- before PostgreSQL takes the target row lock for these direct-DML paths.
ALTER POLICY training_registration_update ON hr.training_registration
  USING (
    EXISTS (SELECT 1 FROM hr.lock_authorized_employee(
      company_id,employee_id,ARRAY['employee.read_sensitive']::text[]))
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_registration.company_id
        AND s.id=training_registration.session_id
        AND (s.branch_id IS NULL
          AND hr.can_access(s.company_id,'training.enroll')
          OR s.branch_id IS NOT NULL
          AND hr.can_access_branch(s.company_id,s.branch_id,'training.enroll')))
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM hr.lock_authorized_employee(
      company_id,employee_id,ARRAY['employee.read_sensitive']::text[]))
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_registration.company_id
        AND s.id=training_registration.session_id
        AND (s.branch_id IS NULL
          AND hr.can_access(s.company_id,'training.enroll')
          OR s.branch_id IS NOT NULL
          AND hr.can_access_branch(s.company_id,s.branch_id,'training.enroll')))
  );

-- Lock employee -> registration -> session in USING before the result tuple is
-- taken. If a session UPDATE is queued for FOR UPDATE, no direct result UPDATE
-- may hold its result row while waiting behind that session lock; API result
-- updates use the same parent-before-result order.
ALTER POLICY training_result_update ON hr.training_result
  USING (
    hr.lock_training_result_scope(
      company_id,employee_id,registration_id,session_id)
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_result.company_id
        AND s.id=training_result.session_id
        AND (s.branch_id IS NULL
          AND (hr.can_access(s.company_id,'training.attendance')
            OR hr.can_access(s.company_id,'training.review'))
          OR s.branch_id IS NOT NULL
          AND (hr.can_access_branch(s.company_id,s.branch_id,'training.attendance')
            OR hr.can_access_branch(s.company_id,s.branch_id,'training.review'))))
  )
  WITH CHECK (
    hr.lock_training_result_scope(
      company_id,employee_id,registration_id,session_id)
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_result.company_id
        AND s.id=training_result.session_id
        AND (s.branch_id IS NULL
          AND (hr.can_access(s.company_id,'training.attendance')
            OR hr.can_access(s.company_id,'training.review'))
          OR s.branch_id IS NOT NULL
          AND (hr.can_access_branch(s.company_id,s.branch_id,'training.attendance')
            OR hr.can_access_branch(s.company_id,s.branch_id,'training.review'))))
  );
