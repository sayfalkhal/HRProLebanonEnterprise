-- F10 invitation-only candidate access scaffold.
-- Stores a SHA-256 token digest and reserved seat identity only; no candidate PII.

CREATE TABLE hr.recruitment_candidate_invitation (
  invitation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  reservation_id uuid NOT NULL,
  seat_ordinal integer NOT NULL CHECK (seat_ordinal>0),
  token_digest text NOT NULL UNIQUE CHECK (token_digest ~ '^[a-f0-9]{64}$'),
  status text NOT NULL DEFAULT 'issued'
    CHECK (status IN ('issued','revoked','consumed','expired')),
  expires_at timestamptz NOT NULL DEFAULT (now()+interval '7 days'),
  revoked_at timestamptz,
  revoked_by uuid REFERENCES hr.app_user(id),
  consumed_at timestamptz,
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_operation uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  replacement_invitation_id uuid,
  UNIQUE(company_id,invitation_id),
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.recruitment_request(company_id,id),
  FOREIGN KEY(company_id,reservation_id)
    REFERENCES hr.recruitment_headcount_reservation(company_id,reservation_id),
  FOREIGN KEY(company_id,replacement_invitation_id)
    REFERENCES hr.recruitment_candidate_invitation(company_id,invitation_id),
  CHECK (expires_at>created_at),
  CHECK ((status='revoked')=(revoked_at IS NOT NULL)),
  CHECK ((status='revoked')=(revoked_by IS NOT NULL)),
  CHECK ((status='consumed')=(consumed_at IS NOT NULL)),
  CHECK (replacement_invitation_id IS NULL
    OR (status IN ('revoked','expired')
      AND replacement_invitation_id<>invitation_id))
);

CREATE UNIQUE INDEX recruitment_candidate_invitation_one_issued_seat
  ON hr.recruitment_candidate_invitation(company_id,reservation_id,seat_ordinal)
  WHERE status='issued';
CREATE INDEX recruitment_candidate_invitation_request_idx
  ON hr.recruitment_candidate_invitation(company_id,request_id,created_at DESC);

CREATE TABLE hr.recruitment_candidate_invitation_event (
  event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  invitation_id uuid NOT NULL,
  version integer NOT NULL CHECK (version>0),
  event_type text NOT NULL CHECK (
    event_type IN ('issued','revoked','consumed','expired','replacement_linked')),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,invitation_id,version),
  FOREIGN KEY(company_id,invitation_id)
    REFERENCES hr.recruitment_candidate_invitation(company_id,invitation_id)
);

-- Extend the existing recruitment scope whitelist for invitation access.
CREATE OR REPLACE FUNCTION hr.recruitment_scope_access(
  p_company uuid,p_branch uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (
      SELECT 1 FROM hr.app_user u JOIN hr.membership m
        ON m.user_id=u.id AND m.company_id=p_company
      JOIN hr.company c ON c.id=p_company AND c.archived_at IS NULL
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL
    )
    AND (p_permission IN (
      'recruitment.request.read','recruitment.request.manage',
      'recruitment.approve.hr','recruitment.approve.senior',
      'recruitment_request.budget_exception.approve',
      'recruitment.approval_policy.manage',
      'recruitment.candidate_invitation.read',
      'recruitment.candidate_invitation.manage'
    ) OR p_permission ~ '^recruitment[.]approve[.]inserted[.][a-z][a-z0-9_]{1,39}$')
    AND CASE
      WHEN p_permission='recruitment.approval_policy.manage'
        THEN p_branch IS NULL AND hr.can_access(p_company,p_permission)
      WHEN p_branch IS NULL THEN
        hr.can_access(p_company,p_permission)
        OR (p_permission='recruitment.request.read'
          AND (hr.can_access(p_company,'recruitment.request.manage')
            OR hr.recruitment_any_approver_access(p_company,NULL)))
      ELSE
        hr.can_access_branch(p_company,p_branch,p_permission)
        OR (p_permission='recruitment.request.read'
          AND (hr.can_access_branch(p_company,p_branch,'recruitment.request.manage')
            OR hr.recruitment_any_approver_access(p_company,p_branch)))
    END
$$;
REVOKE ALL ON FUNCTION hr.recruitment_scope_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_candidate_invitation_access(
  p_company uuid,p_invitation uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT COALESCE((
    SELECT hr.recruitment_request_has_access(
      i.company_id,i.request_id,p_permission)
    FROM hr.recruitment_candidate_invitation i
    WHERE i.company_id=p_company AND i.invitation_id=p_invitation
  ),false)
$$;
REVOKE ALL ON FUNCTION hr.recruitment_candidate_invitation_access(uuid,uuid,text)
  FROM PUBLIC;

CREATE FUNCTION hr.guard_recruitment_candidate_invitation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  actor uuid;
  operation uuid;
  request_status text;
  seat_count integer;
BEGIN
  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'candidate invitation deletion is forbidden'
      USING ERRCODE='42501';
  END IF;
  IF actor IS NULL OR operation IS NULL THEN
    RAISE EXCEPTION 'invitation mutation requires actor and operation'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    SELECT r.status INTO request_status
    FROM hr.recruitment_request r
    WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id
    FOR UPDATE;
  ELSE
    -- UPDATE already holds the invitation row. The parent status-change trigger
    -- locks invitation children first; this read intentionally takes no lock.
    SELECT r.status INTO request_status
    FROM hr.recruitment_request r
    WHERE r.company_id=OLD.company_id AND r.id=OLD.request_id;
  END IF;
  IF request_status IS DISTINCT FROM 'approved' THEN
    RAISE EXCEPTION 'candidate invitation parent request is not approved'
      USING ERRCODE='P0409';
  END IF;

  IF TG_OP='UPDATE' AND OLD.status IN ('revoked','expired')
      AND NEW.status=OLD.status
      AND OLD.replacement_invitation_id IS NULL
      AND NEW.replacement_invitation_id IS NOT NULL THEN
    IF NEW.invitation_id IS DISTINCT FROM OLD.invitation_id
        OR NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.request_id IS DISTINCT FROM OLD.request_id
        OR NEW.reservation_id IS DISTINCT FROM OLD.reservation_id
        OR NEW.seat_ordinal IS DISTINCT FROM OLD.seat_ordinal
        OR NEW.token_digest IS DISTINCT FROM OLD.token_digest
        OR NEW.expires_at IS DISTINCT FROM OLD.expires_at
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
        OR OLD.version>=2147483647
        OR NEW.version<>OLD.version+1
        OR NEW.updated_by IS DISTINCT FROM actor
        OR NEW.last_operation IS DISTINCT FROM operation
        OR NEW.revoked_at IS DISTINCT FROM OLD.revoked_at
        OR NEW.revoked_by IS DISTINCT FROM OLD.revoked_by
        OR NEW.consumed_at IS DISTINCT FROM OLD.consumed_at
        OR NOT EXISTS (
          SELECT 1 FROM hr.recruitment_candidate_invitation replacement
          WHERE replacement.company_id=NEW.company_id
            AND replacement.invitation_id=NEW.replacement_invitation_id
            AND replacement.request_id=NEW.request_id
            AND replacement.reservation_id=NEW.reservation_id
            AND replacement.seat_ordinal=NEW.seat_ordinal
            AND replacement.status='issued'
        ) THEN
      RAISE EXCEPTION 'invalid same-seat replacement link'
        USING ERRCODE='23514';
    END IF;
    RETURN NEW;
  END IF;
  IF TG_OP='INSERT' THEN
    SELECT h.approved_quantity INTO seat_count
    FROM hr.recruitment_headcount_reservation h
    WHERE h.company_id=NEW.company_id AND h.request_id=NEW.request_id
      AND h.reservation_id=NEW.reservation_id
    FOR UPDATE OF h;
    IF request_status IS DISTINCT FROM 'approved'
        OR NEW.seat_ordinal>seat_count
        OR NEW.status<>'issued' OR NEW.version<>1
        OR NEW.created_by<>actor OR NEW.updated_by<>actor
        OR NEW.last_operation<>operation
        OR NEW.revoked_at IS NOT NULL OR NEW.revoked_by IS NOT NULL
        OR NEW.consumed_at IS NOT NULL
        OR NEW.replacement_invitation_id IS NOT NULL
        OR NEW.expires_at<=now() THEN
      RAISE EXCEPTION 'invalid candidate invitation issue'
        USING ERRCODE='23514';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.invitation_id IS DISTINCT FROM OLD.invitation_id
      OR NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.request_id IS DISTINCT FROM OLD.request_id
      OR NEW.reservation_id IS DISTINCT FROM OLD.reservation_id
      OR NEW.seat_ordinal IS DISTINCT FROM OLD.seat_ordinal
      OR NEW.token_digest IS DISTINCT FROM OLD.token_digest
      OR NEW.expires_at IS DISTINCT FROM OLD.expires_at
      OR NEW.created_by IS DISTINCT FROM OLD.created_by
      OR NEW.created_at IS DISTINCT FROM OLD.created_at
      OR NEW.replacement_invitation_id IS DISTINCT FROM OLD.replacement_invitation_id
      OR OLD.version>=2147483647
      OR NEW.version<>OLD.version+1
      OR NEW.updated_by<>actor OR NEW.last_operation<>operation
      OR OLD.status<>'issued' THEN
    RAISE EXCEPTION 'invalid candidate invitation transition'
      USING ERRCODE='23514';
  END IF;
  IF NEW.replacement_invitation_id IS NOT NULL THEN
    IF NEW.status<>'revoked' OR NOT EXISTS (
      SELECT 1 FROM hr.recruitment_candidate_invitation replacement
      WHERE replacement.company_id=NEW.company_id
        AND replacement.invitation_id=NEW.replacement_invitation_id
        AND replacement.request_id=NEW.request_id
        AND replacement.reservation_id=NEW.reservation_id
        AND replacement.seat_ordinal=NEW.seat_ordinal
        AND replacement.status='issued'
    ) THEN
      RAISE EXCEPTION 'replacement invitation must target the same reserved seat'
        USING ERRCODE='23514';
    END IF;
  END IF;
  IF NEW.status='revoked' THEN
    IF NEW.revoked_at IS NULL OR NEW.revoked_by<>actor
        OR NEW.consumed_at IS NOT NULL THEN
      RAISE EXCEPTION 'invalid candidate invitation revoke'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.status='consumed' THEN
    IF NEW.consumed_at IS NULL OR NEW.consumed_at<now()
        OR OLD.expires_at<=now() OR NEW.revoked_at IS NOT NULL
        OR NEW.revoked_by IS NOT NULL THEN
      RAISE EXCEPTION 'invalid candidate invitation consume'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.status='expired' THEN
    IF OLD.expires_at>now() OR NEW.revoked_at IS NOT NULL
        OR NEW.revoked_by IS NOT NULL OR NEW.consumed_at IS NOT NULL THEN
      RAISE EXCEPTION 'invitation cannot expire before expiry'
        USING ERRCODE='23514';
    END IF;
  ELSE
    RAISE EXCEPTION 'invalid candidate invitation transition'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_invitation() FROM PUBLIC;

CREATE TRIGGER recruitment_candidate_invitation_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_candidate_invitation
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_candidate_invitation();

CREATE FUNCTION hr.guard_recruitment_request_invitation_children()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_request_invitation_children$
BEGIN
  IF OLD.status='approved' AND NEW.status IS DISTINCT FROM OLD.status THEN
    PERFORM i.invitation_id
    FROM hr.recruitment_candidate_invitation i
    WHERE i.company_id=OLD.company_id AND i.request_id=OLD.id
    ORDER BY i.invitation_id
    FOR UPDATE;
  END IF;
  RETURN NEW;
END
$guard_recruitment_request_invitation_children$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_request_invitation_children()
  FROM PUBLIC;
CREATE TRIGGER a_recruitment_request_invitation_child_lock
  BEFORE UPDATE OF status ON hr.recruitment_request
  FOR EACH ROW EXECUTE FUNCTION
    hr.guard_recruitment_request_invitation_children();

CREATE FUNCTION hr.guard_recruitment_candidate_invitation_event_presence()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM hr.recruitment_candidate_invitation_event e
    WHERE e.company_id=NEW.company_id
      AND e.invitation_id=NEW.invitation_id
      AND e.version=NEW.version
      AND e.event_type=CASE
        WHEN TG_OP='UPDATE'
          AND NEW.replacement_invitation_id IS DISTINCT FROM OLD.replacement_invitation_id
          THEN 'replacement_linked'
        ELSE NEW.status
      END
      AND e.actor_id=NEW.updated_by
      AND e.operation_id=NEW.last_operation
  ) THEN
    RAISE EXCEPTION 'invitation version lacks matching audit event'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_invitation_event_presence()
  FROM PUBLIC;

CREATE CONSTRAINT TRIGGER recruitment_candidate_invitation_event_presence
  AFTER INSERT OR UPDATE ON hr.recruitment_candidate_invitation
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION
    hr.guard_recruitment_candidate_invitation_event_presence();

CREATE FUNCTION hr.guard_recruitment_candidate_invitation_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  invitation hr.recruitment_candidate_invitation%ROWTYPE;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'candidate invitation events are append-only'
      USING ERRCODE='42501';
  END IF;
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM
        NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'invitation event actor/operation mismatch'
      USING ERRCODE='42501';
  END IF;
  SELECT * INTO invitation FROM hr.recruitment_candidate_invitation i
    WHERE i.company_id=NEW.company_id
      AND i.invitation_id=NEW.invitation_id;
  IF NOT FOUND OR invitation.version<>NEW.version
      OR (NEW.event_type='replacement_linked'
        AND (invitation.status NOT IN ('revoked','expired')
          OR invitation.replacement_invitation_id IS NULL))
      OR (NEW.event_type<>'replacement_linked'
        AND invitation.status<>NEW.event_type) THEN
    RAISE EXCEPTION 'invitation event does not match current state'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_invitation_event()
  FROM PUBLIC;

CREATE TRIGGER recruitment_candidate_invitation_event_guard
  BEFORE INSERT OR UPDATE OR DELETE
  ON hr.recruitment_candidate_invitation_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_candidate_invitation_event();

ALTER TABLE hr.recruitment_candidate_invitation ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_candidate_invitation_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY recruitment_candidate_invitation_read
  ON hr.recruitment_candidate_invitation FOR SELECT USING (
    (hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.request.read')
      AND hr.recruitment_candidate_invitation_access(
        company_id,invitation_id,'recruitment.candidate_invitation.read'))
    OR (hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.request.manage')
      AND hr.recruitment_candidate_invitation_access(
        company_id,invitation_id,'recruitment.candidate_invitation.manage'))
  );
CREATE POLICY recruitment_candidate_invitation_manage
  ON hr.recruitment_candidate_invitation FOR INSERT WITH CHECK (
    created_by=hr.actor_id() AND updated_by=hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.request.manage')
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.candidate_invitation.manage')
  );
CREATE POLICY recruitment_candidate_invitation_update
  ON hr.recruitment_candidate_invitation FOR UPDATE
  USING (hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.request.manage')
    AND hr.recruitment_candidate_invitation_access(
      company_id,invitation_id,'recruitment.candidate_invitation.manage'))
  WITH CHECK (updated_by=hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.request.manage')
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.candidate_invitation.manage'));
CREATE POLICY recruitment_candidate_invitation_event_read
  ON hr.recruitment_candidate_invitation_event FOR SELECT USING (
    (hr.recruitment_candidate_invitation_access(
      company_id,invitation_id,'recruitment.request.read')
      AND hr.recruitment_candidate_invitation_access(
        company_id,invitation_id,'recruitment.candidate_invitation.read'))
    OR (hr.recruitment_candidate_invitation_access(
      company_id,invitation_id,'recruitment.request.manage')
      AND hr.recruitment_candidate_invitation_access(
        company_id,invitation_id,'recruitment.candidate_invitation.manage'))
  );
CREATE POLICY recruitment_candidate_invitation_event_insert
  ON hr.recruitment_candidate_invitation_event FOR INSERT WITH CHECK (
    actor_id=hr.actor_id()
    AND hr.recruitment_candidate_invitation_access(
      company_id,invitation_id,'recruitment.request.manage')
    AND hr.recruitment_candidate_invitation_access(
      company_id,invitation_id,'recruitment.candidate_invitation.manage')
  );
