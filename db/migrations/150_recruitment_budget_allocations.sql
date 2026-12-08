-- F09 exact total budget allocations, dependent on migration 149 and F08/148.
-- Allocation tiers are explicit per-seat amounts over ordinal ranges; no amount
-- is inferred by dividing the requisition total.
ALTER TABLE hr.recruitment_request
  ADD COLUMN budget_allocation_ranges jsonb NOT NULL DEFAULT '[]'::jsonb
    CHECK (jsonb_typeof(budget_allocation_ranges)='array'),
  ADD CONSTRAINT recruitment_request_budget_precision_check
    CHECK (budget_amount IS NULL OR
      (budget_amount>=0 AND scale(budget_amount)<=4
        AND budget_amount<10000000000000000));

ALTER TABLE hr.recruitment_headcount_reservation
  ADD COLUMN approved_budget_amount numeric,
  ADD COLUMN budget_currency text,
  ADD COLUMN released_budget_amount numeric NOT NULL DEFAULT 0
    CHECK (released_budget_amount>=0),
  ADD COLUMN occupied_seat_ordinals integer[] NOT NULL DEFAULT '{}'::integer[],
  ADD CONSTRAINT recruitment_reservation_budget_pair_check
    CHECK ((approved_budget_amount IS NULL)=(budget_currency IS NULL)),
  ADD CONSTRAINT recruitment_reservation_budget_currency_check
    CHECK (budget_currency IS NULL OR budget_currency IN ('USD','LBP')),
  ADD CONSTRAINT recruitment_reservation_budget_precision_check
    CHECK (approved_budget_amount IS NULL OR
      (approved_budget_amount>=0 AND scale(approved_budget_amount)<=4
        AND approved_budget_amount<10000000000000000)),
  ADD CONSTRAINT recruitment_reservation_occupied_quantity_check
    CHECK (cardinality(occupied_seat_ordinals)=occupied_quantity),
  ADD CONSTRAINT recruitment_reservation_released_budget_limit
    CHECK (approved_budget_amount IS NULL
      OR released_budget_amount<=approved_budget_amount);

CREATE FUNCTION hr.recruitment_staffing_plan_line_currency(
  p_company uuid,p_line uuid
) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_staffing_plan_line_currency$
  SELECT l.budget_currency
  FROM hr.staffing_plan_line l
  JOIN hr.staffing_plan p
    ON p.company_id=l.company_id AND p.id=l.plan_id
  WHERE l.company_id=p_company AND l.id=p_line
    AND p.status='draft' AND p.archived_at IS NULL
$recruitment_staffing_plan_line_currency$;
REVOKE ALL ON FUNCTION hr.recruitment_staffing_plan_line_currency(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_staffing_plan_line_budget(
  p_company uuid,p_request uuid
) RETURNS TABLE(budget_amount numeric,budget_currency text)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_staffing_plan_line_budget$
  SELECT l.budget_amount,l.budget_currency
  FROM hr.recruitment_request r
  JOIN hr.staffing_plan_line l
    ON l.company_id=r.company_id AND l.id=r.staffing_plan_line_id
  JOIN hr.staffing_plan p
    ON p.company_id=l.company_id AND p.id=l.plan_id
  WHERE r.company_id=p_company AND r.id=p_request
    AND p.status='draft' AND p.archived_at IS NULL
$recruitment_staffing_plan_line_budget$;
REVOKE ALL ON FUNCTION hr.recruitment_staffing_plan_line_budget(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.guard_recruitment_budget_allocation_input()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_budget_allocation_input$
DECLARE
  line_currency text;
  item jsonb;
  first_ordinal integer;
  last_ordinal integer;
  next_ordinal integer := 1;
  total numeric := 0;
BEGIN
  IF TG_OP='UPDATE'
      AND NEW.budget_allocation_ranges IS NOT DISTINCT FROM OLD.budget_allocation_ranges
      AND NEW.budget_amount IS NOT DISTINCT FROM OLD.budget_amount
      AND NEW.budget_currency IS NOT DISTINCT FROM OLD.budget_currency
      AND NEW.requested_headcount IS NOT DISTINCT FROM OLD.requested_headcount THEN
    RETURN NEW;
  END IF;
  IF TG_OP='UPDATE' AND OLD.status<>'draft' THEN
    RAISE EXCEPTION 'budget allocation input is immutable after submission'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.budget_amount IS NULL THEN
    IF NEW.budget_allocation_ranges<>'[]'::jsonb THEN
      RAISE EXCEPTION 'budget allocations require a total request budget'
        USING ERRCODE='23514';
    END IF;
    RETURN NEW;
  END IF;
  SELECT l.budget_currency INTO line_currency
  FROM hr.staffing_plan_line l
  JOIN hr.staffing_plan p
    ON p.company_id=l.company_id AND p.id=l.plan_id
  WHERE l.company_id=NEW.company_id AND l.id=NEW.staffing_plan_line_id
    AND l.department_id=NEW.department_id
    AND p.status='draft' AND p.archived_at IS NULL;
  IF NOT FOUND OR NEW.budget_currency IS DISTINCT FROM line_currency THEN
    RAISE EXCEPTION 'request currency must match its active staffing-plan line'
      USING ERRCODE='23514';
  END IF;
  IF jsonb_array_length(NEW.budget_allocation_ranges)=0 THEN
    RAISE EXCEPTION 'provide explicit per-seat budget allocation ranges'
      USING ERRCODE='23514';
  END IF;
  FOR item IN
    SELECT value
    FROM jsonb_array_elements(NEW.budget_allocation_ranges) AS e(value)
    ORDER BY (value->>'first_seat_ordinal')::integer
  LOOP
    IF jsonb_typeof(item)<>'object' OR jsonb_object_length(item)<>3
        OR NOT (item ? 'first_seat_ordinal')
        OR NOT (item ? 'last_seat_ordinal')
        OR NOT (item ? 'amount_per_seat') THEN
      RAISE EXCEPTION 'invalid budget allocation range fields'
        USING ERRCODE='23514';
    END IF;
    first_ordinal:=(item->>'first_seat_ordinal')::integer;
    last_ordinal:=(item->>'last_seat_ordinal')::integer;
    IF first_ordinal<>next_ordinal OR last_ordinal<first_ordinal
        OR last_ordinal>NEW.requested_headcount THEN
      RAISE EXCEPTION 'budget allocation ranges must cover each seat ordinal once'
        USING ERRCODE='23514';
    END IF;
    IF jsonb_typeof(item->'amount_per_seat')<>'string'
        OR (item->>'amount_per_seat') IS NULL
        OR (item->>'amount_per_seat') !~ '^(0|[1-9][0-9]{0,15})(\.[0-9]{1,4})?$' THEN
      RAISE EXCEPTION 'invalid explicit per-seat budget amount'
        USING ERRCODE='23514';
    END IF;
    IF scale((item->>'amount_per_seat')::numeric)>4
        OR (item->>'amount_per_seat')::numeric>=10000000000000000 THEN
      RAISE EXCEPTION 'per-seat budget amount exceeds allowed precision'
        USING ERRCODE='23514';
    END IF;
    IF (item->>'amount_per_seat')::numeric<0 THEN
      RAISE EXCEPTION 'invalid explicit per-seat budget amount'
        USING ERRCODE='23514';
    END IF;
    total:=total+(last_ordinal-first_ordinal+1)*(item->>'amount_per_seat')::numeric;
    next_ordinal:=last_ordinal+1;
  END LOOP;
  IF next_ordinal<>NEW.requested_headcount+1 OR total<>NEW.budget_amount THEN
    RAISE EXCEPTION 'allocation ranges must cover all seats and exactly equal the request total'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$guard_recruitment_budget_allocation_input$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_input() FROM PUBLIC;
CREATE TRIGGER recruitment_budget_allocation_input_guard
  BEFORE INSERT OR UPDATE ON hr.recruitment_request
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_budget_allocation_input();

CREATE TABLE hr.recruitment_budget_allocation_range (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  reservation_id uuid NOT NULL,
  staffing_plan_line_id uuid NOT NULL,
  first_seat_ordinal integer NOT NULL CHECK (first_seat_ordinal>0),
  last_seat_ordinal integer NOT NULL CHECK (last_seat_ordinal>=first_seat_ordinal),
  amount_per_seat numeric NOT NULL CHECK (
    amount_per_seat>=0 AND scale(amount_per_seat)<=4
    AND amount_per_seat<10000000000000000),
  budget_currency text NOT NULL CHECK (budget_currency IN ('USD','LBP')),
  released_quantity integer NOT NULL DEFAULT 0 CHECK (
    released_quantity>=0
    AND released_quantity<=last_seat_ordinal-first_seat_ordinal+1),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,reservation_id,first_seat_ordinal),
  FOREIGN KEY(company_id,reservation_id)
    REFERENCES hr.recruitment_headcount_reservation(company_id,reservation_id),
  FOREIGN KEY(company_id,staffing_plan_line_id)
    REFERENCES hr.staffing_plan_line(company_id,id)
);

CREATE INDEX recruitment_budget_allocation_line_currency_idx
  ON hr.recruitment_budget_allocation_range(
    company_id,staffing_plan_line_id,budget_currency,reservation_id);

CREATE FUNCTION hr.guard_recruitment_budget_allocation_range()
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
    FROM unnest(reservation_row.occupied_seat_ordinals) AS ord
    WHERE ord BETWEEN NEW.first_seat_ordinal AND NEW.last_seat_ordinal;
    IF NEW.released_quantity IS DISTINCT FROM OLD.released_quantity
        AND (request_row.status<>'cancelled'
          OR request_row.last_change_kind<>'cancel'
          OR request_row.last_changed_by<>hr.actor_id()
          OR request_row.last_operation<>
            NULLIF(current_setting('hr.operation_id',true),'')::uuid
          OR NEW.released_quantity<>
            (NEW.last_seat_ordinal-NEW.first_seat_ordinal+1)-occupied_in_range) THEN
      RAISE EXCEPTION 'cancellation releases only unoccupied range allocations'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  NEW.updated_at:=now();
  RETURN NEW;
END
$guard_recruitment_budget_allocation_range$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_range() FROM PUBLIC;
CREATE TRIGGER recruitment_budget_allocation_range_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_budget_allocation_range
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_budget_allocation_range();

CREATE FUNCTION hr.recruitment_budget_range_access(
  p_company uuid,p_reservation uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_budget_range_access$
  SELECT COALESCE((
    SELECT hr.recruitment_reservation_access(r.company_id,r.request_id)
    FROM hr.recruitment_headcount_reservation r
    WHERE r.company_id=p_company AND r.reservation_id=p_reservation
  ),false)
$recruitment_budget_range_access$;
REVOKE ALL ON FUNCTION hr.recruitment_budget_range_access(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.guard_recruitment_budget_reservation_update()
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
      OR NEW.budget_currency IS DISTINCT FROM OLD.budget_currency
      OR NEW.occupied_seat_ordinals IS DISTINCT FROM OLD.occupied_seat_ordinals THEN
    RAISE EXCEPTION 'reservation budget and occupied seat identities are immutable here'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.released_budget_amount IS DISTINCT FROM OLD.released_budget_amount THEN
    SELECT * INTO request_row FROM hr.recruitment_request
    WHERE company_id=NEW.company_id AND id=NEW.request_id;
    SELECT COALESCE(sum(a.released_quantity*a.amount_per_seat),0)
      INTO allocated_released
    FROM hr.recruitment_budget_allocation_range a
    WHERE a.company_id=NEW.company_id AND a.reservation_id=NEW.reservation_id;
    IF request_row.status<>'cancelled'
        OR request_row.last_change_kind<>'cancel'
        OR request_row.last_changed_by<>hr.actor_id()
        OR request_row.last_operation<>
          NULLIF(current_setting('hr.operation_id',true),'')::uuid
        OR NEW.released_budget_amount<>allocated_released THEN
      RAISE EXCEPTION 'budget release must match cancelled unoccupied allocations'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$guard_recruitment_budget_reservation_update$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_reservation_update() FROM PUBLIC;
CREATE TRIGGER recruitment_budget_reservation_update_guard
  BEFORE INSERT OR UPDATE ON hr.recruitment_headcount_reservation
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_budget_reservation_update();

CREATE FUNCTION hr.guard_recruitment_budget_allocation_presence()
RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog,hr AS $guard_recruitment_budget_allocation_presence$
DECLARE
  reservation_row hr.recruitment_headcount_reservation%ROWTYPE;
  range_count integer;
  covered_quantity integer;
  first_ordinal integer;
  last_ordinal integer;
  allocated_total numeric;
  allocated_released numeric;
  occupied_in_range integer;
  prior_last integer;
  allocation_row record;
BEGIN
  IF NEW.status='approved' THEN
    SELECT * INTO reservation_row FROM hr.recruitment_headcount_reservation
    WHERE company_id=NEW.company_id AND request_id=NEW.id;
    IF NOT FOUND OR reservation_row.approved_quantity<>NEW.requested_headcount THEN
      RAISE EXCEPTION 'approved request requires one exact quantity reservation'
        USING ERRCODE='P0409';
    END IF;
    SELECT count(*),COALESCE(sum(last_seat_ordinal-first_seat_ordinal+1),0),
      min(first_seat_ordinal),max(last_seat_ordinal),
      COALESCE(sum((last_seat_ordinal-first_seat_ordinal+1)*amount_per_seat),0)
    INTO range_count,covered_quantity,first_ordinal,last_ordinal,allocated_total
    FROM hr.recruitment_budget_allocation_range
    WHERE company_id=NEW.company_id AND reservation_id=reservation_row.reservation_id;
    IF NEW.budget_amount IS NULL THEN
      IF range_count<>0 THEN
        RAISE EXCEPTION 'unbudgeted request cannot create allocation ranges'
          USING ERRCODE='P0409';
      END IF;
    ELSE
      IF range_count=0 OR first_ordinal<>1 OR last_ordinal<>NEW.requested_headcount
          OR covered_quantity<>NEW.requested_headcount
          OR allocated_total<>NEW.budget_amount THEN
        RAISE EXCEPTION 'approved allocation ranges must exactly cover and sum to request'
          USING ERRCODE='P0409';
      END IF;
      prior_last:=0;
      IF range_count<>jsonb_array_length(NEW.budget_allocation_ranges) THEN
        RAISE EXCEPTION 'approved allocation ranges differ from submitted allocations'
          USING ERRCODE='P0409';
      END IF;
      FOR allocation_row IN
        SELECT first_seat_ordinal,last_seat_ordinal,amount_per_seat
        FROM hr.recruitment_budget_allocation_range
        WHERE company_id=NEW.company_id AND reservation_id=reservation_row.reservation_id
        ORDER BY first_seat_ordinal
      LOOP
        IF allocation_row.first_seat_ordinal<>prior_last+1
            OR NOT EXISTS (
              SELECT 1
              FROM jsonb_array_elements(NEW.budget_allocation_ranges) AS e(value)
              WHERE (value->>'first_seat_ordinal')::integer=
                    allocation_row.first_seat_ordinal
                AND (value->>'last_seat_ordinal')::integer=
                    allocation_row.last_seat_ordinal
                AND (value->>'amount_per_seat')::numeric=
                    allocation_row.amount_per_seat
            ) THEN
          RAISE EXCEPTION 'approved allocation ranges differ from submitted allocations'
            USING ERRCODE='P0409';
        END IF;
        prior_last:=allocation_row.last_seat_ordinal;
      END LOOP;
    END IF;
  END IF;
  IF NEW.status='closed' THEN
    SELECT * INTO reservation_row FROM hr.recruitment_headcount_reservation
    WHERE company_id=NEW.company_id AND request_id=NEW.id;
    IF NOT FOUND OR reservation_row.released_quantity <>
        reservation_row.approved_quantity-reservation_row.occupied_quantity THEN
      RAISE EXCEPTION 'closed requests must release every unoccupied reserved seat'
        USING ERRCODE='P0409';
    END IF;
    IF EXISTS (
      SELECT 1 FROM hr.recruitment_budget_allocation_range a
      WHERE a.company_id=NEW.company_id
        AND a.reservation_id=reservation_row.reservation_id
        AND a.released_quantity <>
          (a.last_seat_ordinal-a.first_seat_ordinal+1)-COALESCE((
            SELECT count(*) FROM unnest(reservation_row.occupied_seat_ordinals) AS ord
            WHERE ord BETWEEN a.first_seat_ordinal AND a.last_seat_ordinal
          ),0)
    ) THEN
      RAISE EXCEPTION 'closed requests must release exact unoccupied seat allocations'
        USING ERRCODE='P0409';
    END IF;
    SELECT COALESCE(sum(a.released_quantity*a.amount_per_seat),0)
      INTO allocated_released
    FROM hr.recruitment_budget_allocation_range a
    WHERE a.company_id=NEW.company_id
      AND a.reservation_id=reservation_row.reservation_id;
    IF reservation_row.released_budget_amount<>allocated_released THEN
      RAISE EXCEPTION 'closed request budget release must match explicit unoccupied allocations'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NULL;
END
$guard_recruitment_budget_allocation_presence$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_budget_allocation_presence() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER recruitment_budget_allocation_presence
  AFTER INSERT OR UPDATE ON hr.recruitment_request
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_budget_allocation_presence();

ALTER TABLE hr.recruitment_budget_allocation_range ENABLE ROW LEVEL SECURITY;
CREATE POLICY recruitment_budget_range_read
  ON hr.recruitment_budget_allocation_range FOR SELECT
  USING (hr.recruitment_budget_range_access(company_id,reservation_id));
CREATE POLICY recruitment_budget_range_insert
  ON hr.recruitment_budget_allocation_range FOR INSERT
  WITH CHECK (EXISTS (
    SELECT 1 FROM hr.recruitment_approval_step s
    JOIN hr.recruitment_headcount_reservation r
      ON r.company_id=s.company_id AND r.request_id=s.request_id
    WHERE r.company_id=recruitment_budget_allocation_range.company_id
      AND r.reservation_id=recruitment_budget_allocation_range.reservation_id
      AND s.actor_id=hr.actor_id()
      AND s.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
      AND s.decision='approved'
  ));
CREATE FUNCTION hr.recruitment_budget_range_manage_access(
  p_company uuid,p_reservation uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $recruitment_budget_range_manage_access$
  SELECT COALESCE((
    SELECT hr.recruitment_request_has_access(
      r.company_id,r.request_id,'recruitment.request.manage')
    FROM hr.recruitment_headcount_reservation r
    WHERE r.company_id=p_company AND r.reservation_id=p_reservation
  ),false)
$recruitment_budget_range_manage_access$;
REVOKE ALL ON FUNCTION hr.recruitment_budget_range_manage_access(uuid,uuid) FROM PUBLIC;

CREATE POLICY recruitment_budget_range_update
  ON hr.recruitment_budget_allocation_range FOR UPDATE
  USING (hr.recruitment_budget_range_manage_access(company_id,reservation_id));


-- Reservations are the durable capacity ledger; RLS alone cannot prevent a
-- table owner from deleting one, so enforce archive-only behavior in a trigger.
CREATE FUNCTION hr.prevent_recruitment_headcount_reservation_delete()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $prevent_recruitment_headcount_reservation_delete$
BEGIN
  RAISE EXCEPTION 'recruitment reservations are archive-only'
    USING ERRCODE='42501';
END
$prevent_recruitment_headcount_reservation_delete$;
REVOKE ALL ON FUNCTION hr.prevent_recruitment_headcount_reservation_delete() FROM PUBLIC;

CREATE TRIGGER recruitment_headcount_reservation_no_delete
  BEFORE DELETE ON hr.recruitment_headcount_reservation
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_recruitment_headcount_reservation_delete();
