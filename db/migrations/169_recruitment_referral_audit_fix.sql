-- Keep the T088 referral validation guard in the BEFORE phase, but append the
-- audit event only after the parent referral row exists. Both writes remain in
-- the same PostgreSQL transaction: a failed audit insert rolls back the row.

CREATE OR REPLACE FUNCTION hr.guard_recruitment_referral()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  actor uuid;
  operation uuid;
  request_status text;
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'recruitment referral deletion is forbidden'
      USING ERRCODE='42501';
  END IF;

  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF actor IS NULL OR operation IS NULL THEN
    RAISE EXCEPTION 'referral mutation requires actor and operation'
      USING ERRCODE='42501';
  END IF;

  -- Serialize referral writes with request closure and require the request to
  -- remain approved. Closed requests keep their history but cannot be changed.
  SELECT r.status INTO request_status
  FROM hr.recruitment_request r
  WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id
  FOR UPDATE;
  IF request_status IS DISTINCT FROM 'approved' THEN
    RAISE EXCEPTION 'referral parent request is not approved'
      USING ERRCODE='P0409';
  END IF;

  IF TG_OP='INSERT' THEN
    IF NEW.status IS DISTINCT FROM 'submitted'
        OR NEW.version IS DISTINCT FROM 1 THEN
      RAISE EXCEPTION 'a referral must start as submitted at version one'
        USING ERRCODE='23514';
    END IF;
    -- The referrer is the active company employee bound to the submitting user.
    IF NOT EXISTS (
      SELECT 1
      FROM hr.employee e
      JOIN hr.employee_identity_binding b
        ON b.company_id=e.company_id AND b.employee_id=e.id
      JOIN hr.app_user u ON u.id=b.user_id
      JOIN hr.membership m ON m.company_id=b.company_id AND m.user_id=b.user_id
      WHERE e.company_id=NEW.company_id
        AND e.id=NEW.referrer_employee_id
        AND e.status='active' AND e.archived_at IS NULL
        AND b.user_id=actor AND b.status='active'
        AND u.disabled_at IS NULL
    ) THEN
      RAISE EXCEPTION 'referrer must be an active company-bound employee'
        USING ERRCODE='42501';
    END IF;
    NEW.created_by:=actor;
    NEW.updated_by:=actor;
    NEW.last_operation:=operation;
    NEW.created_at:=clock_timestamp();
    NEW.updated_at:=NEW.created_at;
  ELSE
    IF NEW.referral_id IS DISTINCT FROM OLD.referral_id
        OR NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.request_id IS DISTINCT FROM OLD.request_id
        OR NEW.candidate_identity_id IS DISTINCT FROM OLD.candidate_identity_id
        OR NEW.consent_id IS DISTINCT FROM OLD.consent_id
        OR NEW.referrer_employee_id IS DISTINCT FROM OLD.referrer_employee_id
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
        OR OLD.version>=2147483647
        OR NEW.version<>OLD.version+1 THEN
      RAISE EXCEPTION 'referral identity is immutable and version must advance once'
        USING ERRCODE='23514';
    END IF;
    IF NOT (
      (OLD.status='submitted' AND NEW.status IN ('under_review','withdrawn'))
      OR (OLD.status='under_review' AND NEW.status IN ('accepted','rejected'))
    ) THEN
      RAISE EXCEPTION 'invalid or reopening referral transition'
        USING ERRCODE='23514';
    END IF;
    IF NEW.status='withdrawn' AND NOT EXISTS (
      SELECT 1 FROM hr.employee_identity_binding b
      WHERE b.company_id=OLD.company_id
        AND b.employee_id=OLD.referrer_employee_id
        AND b.user_id=actor AND b.status='active'
    ) THEN
      RAISE EXCEPTION 'only the active referrer may withdraw a submitted referral'
        USING ERRCODE='42501';
    END IF;
    IF NEW.status IN ('under_review','accepted','rejected') AND (
      actor=OLD.created_by OR EXISTS (
      SELECT 1 FROM hr.employee_identity_binding b
      WHERE b.company_id=OLD.company_id
        AND b.employee_id=OLD.referrer_employee_id
        AND b.user_id=actor AND b.status='active'
      )
    ) THEN
      RAISE EXCEPTION 'a referrer cannot review or decide their own referral'
        USING ERRCODE='42501';
    END IF;
    NEW.updated_by:=actor;
    NEW.last_operation:=operation;
    NEW.updated_at:=clock_timestamp();
  END IF;

  RETURN NEW;
END
$$;

CREATE FUNCTION hr.audit_recruitment_referral_after_write()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  INSERT INTO hr.recruitment_referral_event(
    company_id,referral_id,version,event_type,actor_id,operation_id
  ) VALUES (
    NEW.company_id,NEW.referral_id,NEW.version,NEW.status,
    NEW.updated_by,NEW.last_operation
  );
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.audit_recruitment_referral_after_write() FROM PUBLIC;

CREATE TRIGGER recruitment_referral_audit_after_write
  AFTER INSERT OR UPDATE ON hr.recruitment_referral
  FOR EACH ROW EXECUTE FUNCTION hr.audit_recruitment_referral_after_write();
