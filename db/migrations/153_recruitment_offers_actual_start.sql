-- F12 internal structured offers and explicit actual-start confirmation.
-- Candidate send/respond endpoints remain gated by owner-approved legal terms.

CREATE TABLE hr.recruitment_offer (
  offer_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  invitation_id uuid NOT NULL,
  reservation_id uuid NOT NULL,
  seat_ordinal integer NOT NULL CHECK (seat_ordinal>0),
  salary_amount numeric NOT NULL CHECK (
    salary_amount>=0 AND scale(salary_amount)<=4
    AND salary_amount<10000000000000000),
  salary_currency text NOT NULL CHECK (salary_currency IN ('USD','LBP')),
  pay_period text NOT NULL CHECK (pay_period IN ('monthly','daily','hourly')),
  expected_start_date date NOT NULL,
  expires_at timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'draft'
    CHECK (status IN (
      'draft','pending_approval','approved','sent','accepted','rejected',
      'expired','withdrawn','actual_start_confirmed'
    )),
  approved_by uuid REFERENCES hr.app_user(id),
  approved_at timestamptz,
  actual_start_date date,
  employee_id uuid,
  actual_start_confirmed_by uuid REFERENCES hr.app_user(id),
  actual_start_confirmed_at timestamptz,
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  last_change_kind text NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_operation uuid NOT NULL,
  last_operation uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,offer_id),
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.recruitment_request(company_id,id),
  FOREIGN KEY(company_id,invitation_id)
    REFERENCES hr.recruitment_candidate_invitation(company_id,invitation_id),
  FOREIGN KEY(company_id,reservation_id)
    REFERENCES hr.recruitment_headcount_reservation(company_id,reservation_id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  CHECK (expires_at>created_at),
  CHECK ((status='approved' OR status='sent' OR status='accepted'
      OR status='rejected' OR status='expired' OR status='withdrawn'
      OR status='actual_start_confirmed')
    = (approved_by IS NOT NULL AND approved_at IS NOT NULL)),
  CHECK ((status='actual_start_confirmed')
    = (actual_start_date IS NOT NULL
       AND employee_id IS NOT NULL
       AND actual_start_confirmed_by IS NOT NULL
       AND actual_start_confirmed_at IS NOT NULL)),
  CHECK (status='actual_start_confirmed'
    OR (actual_start_date IS NULL AND employee_id IS NULL
      AND actual_start_confirmed_by IS NULL
      AND actual_start_confirmed_at IS NULL))
);

CREATE UNIQUE INDEX recruitment_offer_one_active_seat
  ON hr.recruitment_offer(company_id,reservation_id,seat_ordinal)
  WHERE status IN (
    'draft','pending_approval','approved','sent','accepted',
    'actual_start_confirmed'
  );
CREATE INDEX recruitment_offer_request_idx
  ON hr.recruitment_offer(company_id,request_id,created_at DESC);

CREATE TABLE hr.recruitment_offer_event (
  event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  offer_id uuid NOT NULL,
  version integer NOT NULL CHECK (version>0),
  event_type text NOT NULL CHECK (event_type IN (
    'draft_created','draft_updated','submitted_for_approval',
    'approved','approval_reset','actual_start_confirmed'
  )),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,offer_id,version),
  FOREIGN KEY(company_id,offer_id)
    REFERENCES hr.recruitment_offer(company_id,offer_id)
);

CREATE TABLE hr.recruitment_headcount_reservation_seat (
  company_id uuid NOT NULL,
  reservation_id uuid NOT NULL,
  seat_ordinal integer NOT NULL CHECK (seat_ordinal>0),
  offer_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  actual_start_date date NOT NULL, -- past/today is enforced by the guard trigger
  confirmed_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  confirmed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,reservation_id,seat_ordinal),
  UNIQUE(company_id,offer_id),
  UNIQUE(company_id,employee_id),
  FOREIGN KEY(company_id,reservation_id)
    REFERENCES hr.recruitment_headcount_reservation(company_id,reservation_id),
  FOREIGN KEY(company_id,offer_id)
    REFERENCES hr.recruitment_offer(company_id,offer_id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);

-- Offer permissions are scoped to the same branch/department as the requisition.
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
      'recruitment.candidate_invitation.manage',
      'recruitment.offer.manage','recruitment.offer.approve',
      'recruitment.offer.respond',
      'recruitment.interview.read','recruitment.interview.assign',
      'recruitment.interview.evaluate','recruitment.interview.notes.read'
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

CREATE FUNCTION hr.recruitment_offer_access(
  p_company uuid,p_offer uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT COALESCE((
    SELECT hr.recruitment_request_has_access(
      o.company_id,o.request_id,p_permission)
    FROM hr.recruitment_offer o
    WHERE o.company_id=p_company AND o.offer_id=p_offer
  ),false)
$$;
REVOKE ALL ON FUNCTION hr.recruitment_offer_access(uuid,uuid,text) FROM PUBLIC;

-- Return only a boolean to authorized request managers; do not expose candidate,
-- invitation, or offer details. Dynamic lookups keep earlier migration stages valid.
CREATE FUNCTION hr.recruitment_unresolved_seat_path_exists(
  p_company uuid,p_request uuid
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_unresolved_seat_path_exists$
DECLARE
  reservation uuid;
  occupied integer[];
  unresolved boolean;
BEGIN
  IF NOT hr.recruitment_request_has_access(
      p_company,p_request,'recruitment.request.manage') THEN
    RAISE EXCEPTION 'request management access is required'
      USING ERRCODE='42501';
  END IF;
  SELECT reservation_id,occupied_seat_ordinals
    INTO reservation,occupied
  FROM hr.recruitment_headcount_reservation
  WHERE company_id=p_company AND request_id=p_request;
  IF NOT FOUND THEN
    RETURN true;
  END IF;
  unresolved:=false;
  IF to_regclass('hr.recruitment_candidate_invitation') IS NOT NULL THEN
    EXECUTE 'SELECT EXISTS (
      SELECT 1 FROM hr.recruitment_candidate_invitation i
      WHERE i.company_id=$1 AND i.request_id=$2
        AND i.reservation_id=$3 AND NOT (i.seat_ordinal=ANY($4))
        AND (i.status=''consumed'' OR
          (i.status=''issued'' AND i.expires_at>now()))
    )' INTO unresolved USING p_company,p_request,reservation,occupied;
  END IF;
  IF unresolved THEN RETURN true; END IF;
  IF to_regclass('hr.recruitment_offer') IS NOT NULL THEN
    EXECUTE 'SELECT EXISTS (
      SELECT 1 FROM hr.recruitment_offer o
      WHERE o.company_id=$1 AND o.request_id=$2
        AND o.reservation_id=$3 AND NOT (o.seat_ordinal=ANY($4))
        AND o.status NOT IN (''rejected'',''expired'',''withdrawn'')
    )' INTO unresolved USING p_company,p_request,reservation,occupied;
  END IF;
  RETURN COALESCE(unresolved,true);
END
$recruitment_unresolved_seat_path_exists$;
REVOKE ALL ON FUNCTION hr.recruitment_unresolved_seat_path_exists(uuid,uuid)
  FROM PUBLIC;

-- Lock offer children before an approved request leaves its mutable state.
-- This runs before the close blocker (trigger names are ordered alphabetically),
-- serializing direct offer UPDATEs without child→parent lock inversion.
CREATE FUNCTION hr.lock_offer_children_before_request_exit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $lock_offer_children_before_request_exit$
BEGIN
  IF OLD.status='approved' AND NEW.status IN ('cancelled','closed') THEN
    PERFORM 1
    FROM hr.recruitment_offer o
    WHERE o.company_id=NEW.company_id AND o.request_id=NEW.id
    ORDER BY o.offer_id
    FOR UPDATE;
  END IF;
  RETURN NEW;
END
$lock_offer_children_before_request_exit$;
REVOKE ALL ON FUNCTION hr.lock_offer_children_before_request_exit() FROM PUBLIC;
CREATE TRIGGER a_recruitment_request_offer_child_lock
  BEFORE UPDATE ON hr.recruitment_request
  FOR EACH ROW EXECUTE FUNCTION hr.lock_offer_children_before_request_exit();

CREATE FUNCTION hr.guard_recruitment_request_close_open_path()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_request_close_open_path$
BEGIN
  IF OLD.status IS DISTINCT FROM NEW.status AND NEW.status='closed'
      AND hr.recruitment_unresolved_seat_path_exists(
        NEW.company_id,NEW.id) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'request close blocked by unresolved unoccupied seat path'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$guard_recruitment_request_close_open_path$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_request_close_open_path() FROM PUBLIC;
CREATE TRIGGER recruitment_request_close_open_path_guard
  BEFORE UPDATE ON hr.recruitment_request
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_request_close_open_path();

CREATE FUNCTION hr.guard_recruitment_offer()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  actor uuid;
  operation uuid;
  request_status text;
  invitation_status text;
  invitation_reservation uuid;
  invitation_seat integer;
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

  -- Service mutations lock the parent first. For direct UPDATEs this read is
  -- intentionally nonlocking: the request-side trigger locks offers before
  -- terminal status transitions, so child writes never take child→parent locks.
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
  ELSE
    RAISE EXCEPTION 'invalid offer state transition'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_offer() FROM PUBLIC;

CREATE TRIGGER recruitment_offer_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_offer
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_offer();

CREATE FUNCTION hr.guard_recruitment_offer_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE offer hr.recruitment_offer%ROWTYPE;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'offer events are append-only'
      USING ERRCODE='42501';
  END IF;
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM
        NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'offer event actor/operation mismatch'
      USING ERRCODE='42501';
  END IF;
  SELECT * INTO offer FROM hr.recruitment_offer o
    WHERE o.company_id=NEW.company_id AND o.offer_id=NEW.offer_id;
  IF NOT FOUND OR offer.version<>NEW.version
      OR offer.last_change_kind<>NEW.event_type
      OR offer.last_changed_by<>NEW.actor_id
      OR offer.last_operation<>NEW.operation_id THEN
    RAISE EXCEPTION 'offer event does not match current version'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_offer_event() FROM PUBLIC;

CREATE TRIGGER recruitment_offer_event_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_offer_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_offer_event();

CREATE FUNCTION hr.guard_recruitment_offer_event_presence()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM hr.recruitment_offer_event e
    WHERE e.company_id=NEW.company_id AND e.offer_id=NEW.offer_id
      AND e.version=NEW.version AND e.event_type=NEW.last_change_kind
      AND e.actor_id=NEW.last_changed_by AND e.operation_id=NEW.last_operation
  ) THEN
    RAISE EXCEPTION 'offer version lacks matching audit event'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.status='actual_start_confirmed' AND NOT EXISTS (
    SELECT 1 FROM hr.recruitment_headcount_reservation_seat s
    JOIN hr.recruitment_headcount_reservation h
      ON h.company_id=s.company_id AND h.reservation_id=s.reservation_id
    WHERE s.company_id=NEW.company_id AND s.offer_id=NEW.offer_id
      AND s.reservation_id=NEW.reservation_id
      AND s.seat_ordinal=NEW.seat_ordinal
      AND s.employee_id=NEW.employee_id
      AND s.actual_start_date=NEW.actual_start_date
      AND s.confirmed_by=NEW.actual_start_confirmed_by
      AND s.operation_id=NEW.last_operation
      AND h.occupied_quantity=(
        SELECT count(*) FROM hr.recruitment_headcount_reservation_seat all_seats
        WHERE all_seats.company_id=h.company_id
          AND all_seats.reservation_id=h.reservation_id
      )
  ) THEN
    RAISE EXCEPTION 'actual-start offer lacks its occupied seat and reservation count'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_offer_event_presence()
  FROM PUBLIC;

CREATE CONSTRAINT TRIGGER recruitment_offer_event_presence
  AFTER INSERT OR UPDATE ON hr.recruitment_offer
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_offer_event_presence();

-- Count a confirmed start once per reserved seat.
CREATE FUNCTION hr.guard_recruitment_headcount_reservation_seat()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  actor uuid;
  operation uuid;
  request_status text;
  offer_status text;
  offer_reservation uuid;
  offer_seat integer;
  offer_employee uuid;
  offer_start date;
  offer_actor uuid;
  offer_operation uuid;
  approved integer;
  released integer;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'occupied reservation seats are immutable'
      USING ERRCODE='42501';
  END IF;
  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  SELECT r.status,o.status,o.reservation_id,o.seat_ordinal,o.employee_id,
      o.actual_start_date,o.actual_start_confirmed_by,o.last_operation,
      h.approved_quantity,h.released_quantity
    INTO request_status,offer_status,offer_reservation,offer_seat,offer_employee,
      offer_start,offer_actor,offer_operation,approved,released
  FROM hr.recruitment_offer o
  JOIN hr.recruitment_request r
    ON r.company_id=o.company_id AND r.id=o.request_id
  JOIN hr.recruitment_headcount_reservation h
    ON h.company_id=o.company_id AND h.reservation_id=o.reservation_id
  WHERE o.company_id=NEW.company_id AND o.offer_id=NEW.offer_id;
  IF actor IS NULL OR operation IS NULL
      OR request_status IS DISTINCT FROM 'approved'
      OR offer_status IS DISTINCT FROM 'actual_start_confirmed'
      OR offer_reservation IS DISTINCT FROM NEW.reservation_id
      OR offer_seat IS DISTINCT FROM NEW.seat_ordinal
      OR offer_employee IS DISTINCT FROM NEW.employee_id
      OR offer_start IS DISTINCT FROM NEW.actual_start_date
      OR offer_actor IS DISTINCT FROM actor
      OR offer_operation IS DISTINCT FROM operation
      OR NEW.confirmed_by IS DISTINCT FROM actor
      OR NEW.operation_id IS DISTINCT FROM operation
      OR NEW.actual_start_date>CURRENT_DATE
      OR NEW.seat_ordinal>approved-released THEN
    RAISE EXCEPTION 'occupied seat must match one accepted offer and current reservation'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_headcount_reservation_seat()
  FROM PUBLIC;

CREATE TRIGGER recruitment_headcount_reservation_seat_guard
  BEFORE INSERT OR UPDATE OR DELETE
  ON hr.recruitment_headcount_reservation_seat
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_headcount_reservation_seat();

-- Count a confirmed start once, only when its exact offer/seat update and audit
-- event are in the same transaction. Existing F09 cancellation rules remain.
CREATE OR REPLACE FUNCTION hr.guard_recruitment_headcount_reservation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE request_row hr.recruitment_request%ROWTYPE;
BEGIN
  SELECT * INTO request_row FROM hr.recruitment_request
  WHERE company_id=NEW.company_id AND id=NEW.request_id;
  IF NOT FOUND OR request_row.staffing_plan_line_id<>NEW.staffing_plan_line_id THEN
    RAISE EXCEPTION 'reservation must reference its request staffing-plan line'
      USING ERRCODE='P0409';
  END IF;
  IF TG_OP='INSERT' THEN
    IF request_row.status<>'approved'
        OR request_row.last_change_kind<>'approval'
        OR request_row.last_changed_by<>hr.actor_id()
        OR request_row.last_operation<>
          NULLIF(current_setting('hr.operation_id',true),'')::uuid
        OR NEW.approved_quantity<>request_row.requested_headcount
        OR NEW.occupied_quantity<>0 OR NEW.released_quantity<>0 THEN
      RAISE EXCEPTION 'reservation is created once with final approval quantity'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.reservation_id IS DISTINCT FROM OLD.reservation_id
        OR NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.request_id IS DISTINCT FROM OLD.request_id
        OR NEW.staffing_plan_line_id IS DISTINCT FROM OLD.staffing_plan_line_id
        OR NEW.approved_quantity IS DISTINCT FROM OLD.approved_quantity
        OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'reservation identity and approved quantity are immutable'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.occupied_quantity IS DISTINCT FROM OLD.occupied_quantity THEN
      IF NEW.occupied_quantity<>OLD.occupied_quantity+1
          OR NEW.released_quantity IS DISTINCT FROM OLD.released_quantity
          OR request_row.status<>'approved'
          OR NOT EXISTS (
            SELECT 1 FROM hr.recruitment_offer o
            JOIN hr.recruitment_offer_event e
              ON e.company_id=o.company_id AND e.offer_id=o.offer_id
              AND e.version=o.version
            JOIN hr.recruitment_headcount_reservation_seat s
              ON s.company_id=o.company_id AND s.offer_id=o.offer_id
              AND s.reservation_id=o.reservation_id
              AND s.seat_ordinal=o.seat_ordinal
            WHERE o.company_id=NEW.company_id
              AND o.request_id=NEW.request_id
              AND o.reservation_id=NEW.reservation_id
              AND o.status='actual_start_confirmed'
              AND o.last_change_kind='actual_start_confirmed'
              AND o.last_changed_by=hr.actor_id()
              AND o.last_operation=
                NULLIF(current_setting('hr.operation_id',true),'')::uuid
              AND o.actual_start_date<=CURRENT_DATE
              AND o.employee_id IS NOT NULL
              AND e.event_type='actual_start_confirmed'
              AND e.actor_id=hr.actor_id()
              AND e.operation_id=
                NULLIF(current_setting('hr.operation_id',true),'')::uuid
          ) THEN
        RAISE EXCEPTION 'occupied count requires one audited actual-start offer'
          USING ERRCODE='P0409';
      END IF;
    END IF;
    IF NEW.released_quantity IS DISTINCT FROM OLD.released_quantity
        AND (request_row.status NOT IN ('cancelled','closed')
          OR (request_row.status='cancelled'
            AND request_row.last_change_kind<>'cancel')
          OR (request_row.status='closed'
            AND request_row.last_change_kind<>'close')
          OR request_row.last_changed_by<>hr.actor_id()
          OR request_row.last_operation<>
            NULLIF(current_setting('hr.operation_id',true),'')::uuid
          OR NEW.released_quantity<>
            NEW.approved_quantity-NEW.occupied_quantity
          OR NEW.occupied_quantity IS DISTINCT FROM OLD.occupied_quantity) THEN
      RAISE EXCEPTION 'close/cancellation releases only unoccupied approved quantity'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  NEW.updated_at:=now();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_headcount_reservation() FROM PUBLIC;

CREATE POLICY recruitment_offer_read
  ON hr.recruitment_offer FOR SELECT USING (
    hr.recruitment_offer_access(company_id,offer_id,'recruitment.request.read')
    AND (hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.manage')
      OR hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.approve')
      OR hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.respond'))
  );
ALTER TABLE hr.recruitment_offer ENABLE ROW LEVEL SECURITY;
CREATE POLICY recruitment_offer_insert
  ON hr.recruitment_offer FOR INSERT WITH CHECK (
    created_by=hr.actor_id() AND last_changed_by=hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.request.manage')
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.offer.manage')
  );
CREATE POLICY recruitment_offer_update
  ON hr.recruitment_offer FOR UPDATE
  USING (hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.request.manage')
    AND (hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.manage')
      OR hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.approve')))
  WITH CHECK (last_changed_by=hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.request.manage')
    AND (hr.recruitment_request_has_access(
        company_id,request_id,'recruitment.offer.manage')
      OR hr.recruitment_request_has_access(
        company_id,request_id,'recruitment.offer.approve')));
ALTER TABLE hr.recruitment_offer_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY recruitment_offer_event_read
  ON hr.recruitment_offer_event FOR SELECT USING (
    hr.recruitment_offer_access(company_id,offer_id,'recruitment.request.read')
    AND (hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.manage')
      OR hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.approve')
      OR hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.respond'))
  );
CREATE POLICY recruitment_offer_event_insert
  ON hr.recruitment_offer_event FOR INSERT WITH CHECK (
    actor_id=hr.actor_id()
    AND EXISTS (
      SELECT 1 FROM hr.recruitment_offer o
      WHERE o.company_id=recruitment_offer_event.company_id
        AND o.offer_id=recruitment_offer_event.offer_id
        AND hr.recruitment_request_has_access(
          o.company_id,o.request_id,'recruitment.request.manage')
    )
    AND (hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.manage')
      OR hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.approve'))
  );

ALTER TABLE hr.recruitment_headcount_reservation_seat ENABLE ROW LEVEL SECURITY;
CREATE POLICY recruitment_headcount_reservation_seat_read
  ON hr.recruitment_headcount_reservation_seat FOR SELECT USING (
    hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.manage')
    OR hr.recruitment_offer_access(company_id,offer_id,'recruitment.offer.approve')
  );
CREATE POLICY recruitment_headcount_reservation_seat_insert
  ON hr.recruitment_headcount_reservation_seat FOR INSERT WITH CHECK (
    confirmed_by=hr.actor_id()
    AND EXISTS (
      SELECT 1 FROM hr.recruitment_offer o
      WHERE o.company_id=recruitment_headcount_reservation_seat.company_id
        AND o.offer_id=recruitment_headcount_reservation_seat.offer_id
        AND hr.recruitment_request_has_access(
          o.company_id,o.request_id,'recruitment.request.manage')
    )
    AND hr.recruitment_offer_access(
      company_id,offer_id,'recruitment.offer.manage')
  );

-- Migration150 introduced a legacy occupied ordinal array for budget release.
-- Mirror the canonical F12 seat ledger into that array so existing checks hold,
-- while deriving cancellation releases from the immutable seat ledger.
CREATE OR REPLACE FUNCTION hr.guard_recruitment_budget_allocation_range()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_budget_allocation_range$
DECLARE
  reservation_row hr.recruitment_headcount_reservation%ROWTYPE;
  request_row hr.recruitment_request%ROWTYPE;
  occupied_in_range integer;
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'budget allocation ranges are retained for audit'
      USING ERRCODE='P0409';
  END IF;
  SELECT * INTO reservation_row
  FROM hr.recruitment_headcount_reservation
  WHERE company_id=NEW.company_id AND reservation_id=NEW.reservation_id;
  IF NOT FOUND OR reservation_row.staffing_plan_line_id<>NEW.staffing_plan_line_id
      OR reservation_row.budget_currency<>NEW.budget_currency
      OR NEW.last_seat_ordinal>reservation_row.approved_quantity THEN
    RAISE EXCEPTION 'allocation range must belong to its exact reservation and line'
      USING ERRCODE='P0409';
  END IF;
  SELECT * INTO request_row FROM hr.recruitment_request
  WHERE company_id=reservation_row.company_id AND id=reservation_row.request_id;
  IF TG_OP='INSERT' THEN
    IF request_row.status<>'approved'
        OR request_row.last_change_kind<>'approval'
        OR request_row.last_changed_by<>hr.actor_id()
        OR request_row.last_operation<>
          NULLIF(current_setting('hr.operation_id',true),'')::uuid
        OR NEW.released_quantity<>0 THEN
      RAISE EXCEPTION 'budget allocation ranges are inserted at final approval'
        USING ERRCODE='P0409';
    END IF;
    IF EXISTS (
      SELECT 1 FROM hr.recruitment_budget_allocation_range a
      WHERE a.company_id=NEW.company_id AND a.reservation_id=NEW.reservation_id
        AND a.first_seat_ordinal<=NEW.last_seat_ordinal
        AND NEW.first_seat_ordinal<=a.last_seat_ordinal
    ) THEN
      RAISE EXCEPTION 'budget allocation ranges may not overlap'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.id IS DISTINCT FROM OLD.id
        OR NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.reservation_id IS DISTINCT FROM OLD.reservation_id
        OR NEW.staffing_plan_line_id IS DISTINCT FROM OLD.staffing_plan_line_id
        OR NEW.first_seat_ordinal IS DISTINCT FROM OLD.first_seat_ordinal
        OR NEW.last_seat_ordinal IS DISTINCT FROM OLD.last_seat_ordinal
        OR NEW.amount_per_seat IS DISTINCT FROM OLD.amount_per_seat
        OR NEW.budget_currency IS DISTINCT FROM OLD.budget_currency
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
        OR NEW.released_quantity<OLD.released_quantity THEN
      RAISE EXCEPTION 'approved allocation ranges are immutable except cancellation release'
        USING ERRCODE='P0409';
    END IF;
    SELECT count(*) INTO occupied_in_range
    FROM hr.recruitment_headcount_reservation_seat s
    WHERE s.company_id=NEW.company_id AND s.reservation_id=NEW.reservation_id
      AND s.seat_ordinal BETWEEN NEW.first_seat_ordinal AND NEW.last_seat_ordinal;
    IF NEW.released_quantity IS DISTINCT FROM OLD.released_quantity
        AND (request_row.status NOT IN ('cancelled','closed')
          OR (request_row.status='cancelled'
            AND request_row.last_change_kind<>'cancel')
          OR (request_row.status='closed'
            AND request_row.last_change_kind<>'close')
          OR request_row.last_changed_by<>hr.actor_id()
          OR request_row.last_operation<>
            NULLIF(current_setting('hr.operation_id',true),'')::uuid
          OR NEW.released_quantity<>
            (NEW.last_seat_ordinal-NEW.first_seat_ordinal+1)-occupied_in_range) THEN
      RAISE EXCEPTION 'close/cancellation releases only unoccupied range allocations'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  NEW.updated_at:=now();
  RETURN NEW;
END
$guard_recruitment_budget_allocation_range$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_range() FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.guard_recruitment_budget_reservation_update()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_budget_reservation_update$
DECLARE
  request_row hr.recruitment_request%ROWTYPE;
  allocated_released numeric;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.approved_budget_amount IS DISTINCT FROM (
        SELECT r.budget_amount FROM hr.recruitment_request r
        WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id)
        OR NEW.budget_currency IS DISTINCT FROM (
        SELECT r.budget_currency FROM hr.recruitment_request r
        WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id)
        OR NEW.released_budget_amount<>0
        OR cardinality(NEW.occupied_seat_ordinals)<>0 THEN
      RAISE EXCEPTION 'reservation budget snapshot must match the approved request'
        USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.approved_budget_amount IS DISTINCT FROM OLD.approved_budget_amount
      OR NEW.budget_currency IS DISTINCT FROM OLD.budget_currency THEN
    RAISE EXCEPTION 'reservation budget snapshot is immutable'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.occupied_seat_ordinals IS DISTINCT FROM OLD.occupied_seat_ordinals
      AND (cardinality(NEW.occupied_seat_ordinals)<>
           cardinality(OLD.occupied_seat_ordinals)+1
        OR NOT NEW.occupied_seat_ordinals @> OLD.occupied_seat_ordinals
        OR NOT EXISTS (
          SELECT 1 FROM hr.recruitment_offer o
          JOIN hr.recruitment_offer_event e
            ON e.company_id=o.company_id AND e.offer_id=o.offer_id
              AND e.version=o.version
          JOIN hr.recruitment_headcount_reservation_seat s
            ON s.company_id=o.company_id AND s.offer_id=o.offer_id
              AND s.reservation_id=o.reservation_id
              AND s.seat_ordinal=o.seat_ordinal
          WHERE o.company_id=NEW.company_id
            AND o.request_id=NEW.request_id
            AND o.reservation_id=NEW.reservation_id
            AND o.status='actual_start_confirmed'
            AND o.last_change_kind='actual_start_confirmed'
            AND o.last_changed_by=hr.actor_id()
            AND o.last_operation=
              NULLIF(current_setting('hr.operation_id',true),'')::uuid
            AND s.seat_ordinal=ANY(NEW.occupied_seat_ordinals)
            AND NOT s.seat_ordinal=ANY(OLD.occupied_seat_ordinals)
            AND e.event_type='actual_start_confirmed'
            AND e.actor_id=hr.actor_id()
            AND e.operation_id=
              NULLIF(current_setting('hr.operation_id',true),'')::uuid
        )) THEN
    RAISE EXCEPTION 'occupied seat identity requires one audited actual start'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.released_budget_amount IS DISTINCT FROM OLD.released_budget_amount THEN
    SELECT * INTO request_row FROM hr.recruitment_request
    WHERE company_id=NEW.company_id AND id=NEW.request_id;
    SELECT COALESCE(sum(a.released_quantity*a.amount_per_seat),0)
      INTO allocated_released
    FROM hr.recruitment_budget_allocation_range a
    WHERE a.company_id=NEW.company_id AND a.reservation_id=NEW.reservation_id;
    IF request_row.status NOT IN ('cancelled','closed')
        OR (request_row.status='cancelled'
          AND request_row.last_change_kind<>'cancel')
        OR (request_row.status='closed'
          AND request_row.last_change_kind<>'close')
        OR request_row.last_changed_by<>hr.actor_id()
        OR request_row.last_operation<>
          NULLIF(current_setting('hr.operation_id',true),'')::uuid
        OR NEW.released_budget_amount<>allocated_released THEN
      RAISE EXCEPTION 'budget release must match closed/cancelled unoccupied allocations'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$guard_recruitment_budget_reservation_update$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_reservation_update() FROM PUBLIC;

-- Expose only an occupied ordinal count to authorized request managers. This
-- keeps cancellation functional under seat-table RLS without exposing employee IDs.
CREATE FUNCTION hr.recruitment_occupied_seat_count(
  p_company uuid,p_reservation uuid,p_first integer,p_last integer
) RETURNS integer
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_occupied_seat_count$
DECLARE
  request_id uuid;
  occupied integer;
BEGIN
  SELECT r.request_id INTO request_id
  FROM hr.recruitment_headcount_reservation r
  WHERE r.company_id=p_company AND r.reservation_id=p_reservation;
  IF request_id IS NULL OR p_first<1 OR p_last<p_first
      OR NOT hr.recruitment_request_has_access(
        p_company,request_id,'recruitment.request.manage') THEN
    RAISE EXCEPTION 'request management access is required for occupied count'
      USING ERRCODE='42501';
  END IF;
  SELECT count(*) INTO occupied
  FROM hr.recruitment_headcount_reservation_seat s
  WHERE s.company_id=p_company AND s.reservation_id=p_reservation
    AND s.seat_ordinal BETWEEN p_first AND p_last;
  RETURN occupied;
END
$recruitment_occupied_seat_count$;
REVOKE ALL ON FUNCTION hr.recruitment_occupied_seat_count(uuid,uuid,integer,integer)
  FROM PUBLIC;
