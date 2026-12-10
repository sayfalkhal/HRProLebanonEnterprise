-- F12 lifecycle transitions are only usable after a separately approved
-- legal activation. This migration deliberately seeds the gate as disabled.
CREATE TABLE hr.recruitment_offer_lifecycle_gate (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  enabled boolean NOT NULL DEFAULT false,
  legal_basis_reference text,
  enabled_by uuid REFERENCES hr.app_user(id),
  enabled_at timestamptz,
  CHECK ((enabled=false AND legal_basis_reference IS NULL
      AND enabled_by IS NULL AND enabled_at IS NULL)
    OR (enabled=true AND legal_basis_reference IS NOT NULL
      AND btrim(legal_basis_reference)<>''
      AND enabled_by IS NOT NULL AND enabled_at IS NOT NULL))
);
INSERT INTO hr.recruitment_offer_lifecycle_gate(singleton,enabled)
VALUES(true,false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_offer_lifecycle_gate FROM PUBLIC;
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_offer_lifecycle_gate FROM hr_app;

CREATE FUNCTION hr.recruitment_offer_lifecycle_enabled()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT COALESCE((SELECT enabled
    FROM hr.recruitment_offer_lifecycle_gate WHERE singleton),false)
$$;
REVOKE ALL ON FUNCTION hr.recruitment_offer_lifecycle_enabled() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION hr.recruitment_offer_lifecycle_enabled() TO hr_app;

ALTER TABLE hr.recruitment_offer_event
  DROP CONSTRAINT IF EXISTS recruitment_offer_event_event_type_check;
ALTER TABLE hr.recruitment_offer_event
  ADD CONSTRAINT recruitment_offer_event_event_type_check CHECK (
    event_type IN (
      'draft_created','draft_updated','submitted_for_approval',
      'approved','approval_reset','actual_start_confirmed',
      'offer_sent','offer_accepted','offer_rejected','offer_expired'
    )
  );

-- Preserve the T153 checks and add the versioned, event-backed lifecycle path.
CREATE OR REPLACE FUNCTION hr.guard_recruitment_offer()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  actor uuid;
  operation uuid;
  request_status text;
  invitation_status text;
  invitation_reservation uuid;
  invitation_seat integer;
  lifecycle_enabled boolean;
BEGIN
  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF actor IS NULL OR operation IS NULL THEN
    RAISE EXCEPTION 'offer mutation requires actor and operation'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'offer deletion is forbidden'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    SELECT r.status,i.status,i.reservation_id,i.seat_ordinal
      INTO request_status,invitation_status,invitation_reservation,invitation_seat
    FROM hr.recruitment_request r
    JOIN hr.recruitment_candidate_invitation i
      ON i.company_id=r.company_id AND i.request_id=r.id
    JOIN hr.recruitment_headcount_reservation h
      ON h.company_id=r.company_id AND h.request_id=r.id
    WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id
      AND i.invitation_id=NEW.invitation_id
      AND h.reservation_id=NEW.reservation_id
    FOR UPDATE OF r;
    IF request_status IS DISTINCT FROM 'approved'
        OR invitation_status IS DISTINCT FROM 'consumed'
        OR invitation_reservation IS DISTINCT FROM NEW.reservation_id
        OR invitation_seat IS DISTINCT FROM NEW.seat_ordinal
        OR NEW.status<>'draft' OR NEW.version<>1
        OR NEW.last_change_kind<>'draft_created'
        OR NEW.created_by<>actor OR NEW.last_changed_by<>actor
        OR NEW.created_operation<>operation OR NEW.last_operation<>operation
        OR NEW.approved_by IS NOT NULL OR NEW.approved_at IS NOT NULL
        OR NEW.actual_start_date IS NOT NULL OR NEW.employee_id IS NOT NULL
        OR NEW.expires_at<=now() THEN
      RAISE EXCEPTION 'invalid offer creation'
        USING ERRCODE='23514';
    END IF;
    RETURN NEW;
  END IF;

  SELECT status INTO request_status
  FROM hr.recruitment_request
  WHERE company_id=OLD.company_id AND id=OLD.request_id;
  IF request_status IS DISTINCT FROM 'approved' THEN
    RAISE EXCEPTION 'offer mutations require an approved parent request'
      USING ERRCODE='42501';
  END IF;

  IF OLD.version>=2147483647 THEN
    RAISE EXCEPTION 'offer version is exhausted'
      USING ERRCODE='P0409';
  END IF;

  IF NEW.offer_id IS DISTINCT FROM OLD.offer_id
      OR NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.request_id IS DISTINCT FROM OLD.request_id
      OR NEW.invitation_id IS DISTINCT FROM OLD.invitation_id
      OR NEW.reservation_id IS DISTINCT FROM OLD.reservation_id
      OR NEW.seat_ordinal IS DISTINCT FROM OLD.seat_ordinal
      OR NEW.created_by IS DISTINCT FROM OLD.created_by
      OR NEW.created_operation IS DISTINCT FROM OLD.created_operation
      OR NEW.created_at IS DISTINCT FROM OLD.created_at
      OR NEW.version<>OLD.version+1
      OR NEW.last_changed_by<>actor OR NEW.last_operation<>operation THEN
    RAISE EXCEPTION 'offer identity or version is immutable'
      USING ERRCODE='23514';
  END IF;

  IF NEW.status='approved' THEN
    IF OLD.status<>'pending_approval'
        OR NEW.last_change_kind<>'approved'
        OR NEW.approved_by<>actor OR actor=OLD.created_by
        OR NEW.approved_at IS NULL
        OR (NEW.salary_amount,NEW.salary_currency,NEW.pay_period,
            NEW.expected_start_date,NEW.expires_at) IS DISTINCT FROM
           (OLD.salary_amount,OLD.salary_currency,OLD.pay_period,
            OLD.expected_start_date,OLD.expires_at)
        OR NEW.actual_start_date IS NOT NULL THEN
      RAISE EXCEPTION 'offer approval requires a distinct authorized actor'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.status='pending_approval' AND OLD.status='approved' THEN
    IF NEW.last_change_kind<>'approval_reset'
        OR NEW.approved_by IS NOT NULL OR NEW.approved_at IS NOT NULL THEN
      RAISE EXCEPTION 'editing approved terms must reset approval'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.status='draft' AND OLD.status='draft' THEN
    IF NEW.last_change_kind<>'draft_updated'
        OR NEW.approved_by IS NOT NULL OR NEW.approved_at IS NOT NULL THEN
      RAISE EXCEPTION 'invalid draft edit'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.status='pending_approval' AND OLD.status='draft' THEN
    IF NEW.last_change_kind<>'submitted_for_approval'
        OR NEW.approved_by IS NOT NULL OR NEW.approved_at IS NOT NULL THEN
      RAISE EXCEPTION 'invalid offer submission'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.status='actual_start_confirmed' AND OLD.status='accepted' THEN
    IF NEW.last_change_kind<>'actual_start_confirmed'
        OR NEW.actual_start_date IS NULL
        OR NEW.actual_start_date>CURRENT_DATE
        OR NEW.employee_id IS NULL
        OR NEW.actual_start_confirmed_by<>actor
        OR NEW.actual_start_confirmed_at IS NULL
        OR (NEW.salary_amount,NEW.salary_currency,NEW.pay_period,
            NEW.expected_start_date,NEW.expires_at,NEW.approved_by,
            NEW.approved_at) IS DISTINCT FROM
           (OLD.salary_amount,OLD.salary_currency,OLD.pay_period,
            OLD.expected_start_date,OLD.expires_at,OLD.approved_by,
            OLD.approved_at)
        OR NOT EXISTS (
          SELECT 1 FROM hr.employee e
          WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
        ) THEN
      RAISE EXCEPTION 'invalid actual-start confirmation'
        USING ERRCODE='23514';
    END IF;
  ELSIF (NEW.status,NEW.last_change_kind) IN
      (('sent','offer_sent'),('accepted','offer_accepted'),
       ('rejected','offer_rejected'),('expired','offer_expired')) THEN
    lifecycle_enabled:=hr.recruitment_offer_lifecycle_enabled();
    IF NOT lifecycle_enabled THEN
      RAISE EXCEPTION 'offer_lifecycle_disabled'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.approved_by IS DISTINCT FROM OLD.approved_by
        OR NEW.approved_at IS DISTINCT FROM OLD.approved_at
        OR (NEW.salary_amount,NEW.salary_currency,NEW.pay_period,
            NEW.expected_start_date,NEW.expires_at,NEW.actual_start_date,
            NEW.employee_id,NEW.actual_start_confirmed_by,
            NEW.actual_start_confirmed_at) IS DISTINCT FROM
           (OLD.salary_amount,OLD.salary_currency,OLD.pay_period,
            OLD.expected_start_date,OLD.expires_at,OLD.actual_start_date,
            OLD.employee_id,OLD.actual_start_confirmed_by,
            OLD.actual_start_confirmed_at) THEN
      RAISE EXCEPTION 'offer lifecycle cannot alter approved terms'
        USING ERRCODE='23514';
    END IF;
    IF NEW.last_change_kind='offer_sent' THEN
      IF OLD.status<>'approved' OR NEW.status<>'sent'
          OR OLD.expires_at<=now() THEN
        RAISE EXCEPTION 'offer send requires approved unexpired offer'
          USING ERRCODE='23514';
      END IF;
    ELSIF NEW.last_change_kind IN ('offer_accepted','offer_rejected') THEN
      IF OLD.status<>'sent' OR OLD.expires_at<=now() THEN
        RAISE EXCEPTION 'offer response requires sent unexpired offer'
          USING ERRCODE='23514';
      END IF;
    ELSIF NEW.last_change_kind='offer_expired' THEN
      IF OLD.status<>'sent' OR OLD.expires_at>now() THEN
        RAISE EXCEPTION 'offer expiration requires elapsed sent offer'
          USING ERRCODE='23514';
      END IF;
    END IF;
  ELSE
    RAISE EXCEPTION 'invalid offer state transition'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_offer() FROM PUBLIC;
