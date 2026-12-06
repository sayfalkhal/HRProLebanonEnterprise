-- Serialize training-result creation and updates with session-scope changes.
-- Migration117 remains immutable; this additive replacement keeps result
-- writes authorized against a stable session branch for direct database DML.
-- Registration transitions retain registration -> session order (migration130);
-- result UPDATE already holds its result row before the trigger pins the session.
CREATE OR REPLACE FUNCTION hr.guard_training_result_transition()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
DECLARE
  session_branch uuid;
  registration_status text;
BEGIN
  IF TG_OP='INSERT' THEN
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
    -- Pin the branch through authorization so a concurrent session move
    -- cannot change the scope midway through a direct result update.
    SELECT s.branch_id INTO session_branch FROM hr.training_session s
      WHERE s.company_id=OLD.company_id AND s.id=OLD.session_id
      FOR SHARE;
    IF NOT hr.employee_has_access(OLD.company_id,OLD.employee_id,'employee.read_sensitive')
      OR NOT CASE WHEN session_branch IS NULL
        THEN hr.can_access(OLD.company_id,'training.review')
        ELSE hr.can_access_branch(OLD.company_id,session_branch,'training.review') END THEN
      RAISE EXCEPTION 'training result reviewer is outside scope' USING ERRCODE='42501';
    END IF;
  ELSE
    SELECT s.branch_id INTO session_branch FROM hr.training_session s
      WHERE s.company_id=OLD.company_id AND s.id=OLD.session_id
      FOR SHARE;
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
