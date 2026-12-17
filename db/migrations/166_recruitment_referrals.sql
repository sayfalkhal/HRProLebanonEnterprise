-- F13 referral schema scaffold.
-- Dependency order: recruitment request/employee identity bindings (149/126),
-- then F10 candidate identity and consent ledger (165), then this migration.
-- T089 owns scoped permission policy; T090 owns atomic reference consumption,
-- idempotent writes, and integration. Keep all F13 access and intake denied here.
-- Store only the stable internal identity and consent row identifiers. Never
-- copy candidate PII or an F10 opaque token/digest into the referral schema.

CREATE TABLE hr.recruitment_referral (
  referral_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  request_id uuid NOT NULL,
  candidate_identity_id uuid NOT NULL,
  consent_id uuid NOT NULL,
  referrer_employee_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'submitted'
    CHECK (status IN ('submitted','under_review','accepted','rejected','withdrawn')),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL,
  updated_by uuid NOT NULL,
  last_operation uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,referral_id),
  -- One referral per company, request, and stable candidate identity. Rejected
  -- and withdrawn rows remain present and continue to occupy this key.
  UNIQUE(company_id,request_id,candidate_identity_id),
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.recruitment_request(company_id,id),
  FOREIGN KEY(company_id,candidate_identity_id)
    REFERENCES hr.recruitment_candidate_identity(company_id,candidate_identity_id),
  FOREIGN KEY(company_id,candidate_identity_id,consent_id)
    REFERENCES hr.recruitment_candidate_consent(
      company_id,candidate_identity_id,consent_id),
  FOREIGN KEY(company_id,referrer_employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,created_by)
    REFERENCES hr.membership(company_id,user_id),
  FOREIGN KEY(company_id,updated_by)
    REFERENCES hr.membership(company_id,user_id)
);

CREATE INDEX recruitment_referral_request_idx
  ON hr.recruitment_referral(company_id,request_id,status,created_at DESC);
CREATE INDEX recruitment_referral_referrer_idx
  ON hr.recruitment_referral(company_id,referrer_employee_id,created_at DESC);

CREATE TABLE hr.recruitment_referral_event (
  event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  referral_id uuid NOT NULL,
  version integer NOT NULL CHECK (version > 0),
  event_type text NOT NULL
    CHECK (event_type IN ('submitted','under_review','accepted','rejected','withdrawn')),
  actor_id uuid NOT NULL,
  operation_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,referral_id,version),
  UNIQUE(company_id,referral_id,operation_id),
  FOREIGN KEY(company_id,referral_id)
    REFERENCES hr.recruitment_referral(company_id,referral_id),
  FOREIGN KEY(company_id,actor_id)
    REFERENCES hr.membership(company_id,user_id)
);
CREATE INDEX recruitment_referral_event_timeline_idx
  ON hr.recruitment_referral_event(company_id,referral_id,version);

CREATE FUNCTION hr.guard_recruitment_referral_event_append_only()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'recruitment referral events are append only'
    USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_referral_event_append_only()
  FROM PUBLIC;
CREATE TRIGGER recruitment_referral_event_append_only
  BEFORE UPDATE OR DELETE OR TRUNCATE ON hr.recruitment_referral_event
  FOR EACH STATEMENT
  EXECUTE FUNCTION hr.guard_recruitment_referral_event_append_only();

CREATE FUNCTION hr.guard_recruitment_referral()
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

  INSERT INTO hr.recruitment_referral_event(
    company_id,referral_id,version,event_type,actor_id,operation_id
  ) VALUES (
    NEW.company_id,NEW.referral_id,NEW.version,NEW.status,actor,operation
  );
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_referral() FROM PUBLIC;
CREATE TRIGGER recruitment_referral_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_referral
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_referral();

-- This schema remains deliberately unavailable until F10 privacy decisions,
-- T089 permissions, T090 atomic identity-reference consumption/audit, and the
-- approved F13 integration sequence are complete.
ALTER TABLE hr.recruitment_referral ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_referral FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_referral_activation_gate
  ON hr.recruitment_referral AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_referral FROM PUBLIC,hr_app;

ALTER TABLE hr.recruitment_referral_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_referral_event FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_referral_event_activation_gate
  ON hr.recruitment_referral_event AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_referral_event FROM PUBLIC,hr_app;
