-- F28 lot accounting: reductions are append-only allocations against positive
-- ledger entries. Migration112 remains immutable and is the prerequisite.
ALTER TABLE hr.employee_leave_balance_ledger
  ADD COLUMN allocation_required boolean NOT NULL DEFAULT false,
  ADD COLUMN allocation_target_lot_id uuid,
  ADD COLUMN allocation_policy_id uuid,
  ADD COLUMN allocation_policy_version integer,
  ADD COLUMN allocation_rule_id uuid,
  ADD CONSTRAINT employee_leave_balance_ledger_allocation_required_check
    CHECK (NOT allocation_required OR
      (amount<0 AND event_type IN (
        'adjustment','carryover_expiry','expiry','cap'))),
  ADD CONSTRAINT employee_leave_balance_ledger_allocation_target_check
    CHECK ((event_type='expiry')=(allocation_target_lot_id IS NOT NULL)),
  ADD CONSTRAINT employee_leave_balance_ledger_allocation_policy_check
    CHECK ((allocation_policy_id IS NULL)=(allocation_policy_version IS NULL)
      AND (allocation_policy_id IS NULL)=(allocation_rule_id IS NULL)
      AND (event_type='adjustment' AND amount<0
        OR allocation_policy_id IS NULL)),
  ADD CONSTRAINT employee_leave_balance_ledger_adjustment_rule_check
    CHECK (event_type<>'adjustment' OR amount>=0 OR allocation_policy_id IS NOT NULL),
  ADD CONSTRAINT employee_leave_balance_ledger_allocation_policy_fk
    FOREIGN KEY(company_id,allocation_policy_id)
      REFERENCES hr.company_leave_balance_policy(company_id,id);
CREATE UNIQUE INDEX employee_leave_balance_ledger_lot_fk_idx
  ON hr.employee_leave_balance_ledger(company_id,employee_id,leave_type,id);

CREATE TABLE hr.employee_leave_balance_lot (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  leave_type text NOT NULL CHECK (leave_type IN
    ('annual','sick','unpaid','personal','other')),
  source_ledger_id uuid NOT NULL,
  unit text NOT NULL CHECK (unit IN ('days','hours')),
  original_amount numeric NOT NULL CHECK (
    original_amount>0 AND original_amount=trunc(original_amount,6)),
  effective_on date NOT NULL,
  expires_on date,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,source_ledger_id),
  UNIQUE(company_id,employee_id,leave_type,id),
  CHECK (id=source_ledger_id),
  CHECK (expires_on IS NULL OR expires_on>effective_on),
  FOREIGN KEY(company_id,employee_id,leave_type,source_ledger_id)
    REFERENCES hr.employee_leave_balance_ledger(
      company_id,employee_id,leave_type,id)
    DEFERRABLE INITIALLY DEFERRED
);
CREATE INDEX employee_leave_balance_lot_fifo_idx
  ON hr.employee_leave_balance_lot(
    company_id,employee_id,leave_type,effective_on,id);
CREATE INDEX employee_leave_balance_lot_expiry_idx
  ON hr.employee_leave_balance_lot(
    company_id,employee_id,leave_type,expires_on,effective_on,id)
  WHERE expires_on IS NOT NULL;

-- Backfill existing positive source rows before the insert trigger is enabled.
-- Historical reductions cannot be assigned to source lots without inventing
-- which grant they consumed, so refuse that state rather than guessing.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_ledger l
    WHERE l.amount<0
      AND (l.event_type='adjustment' OR l.event_type IN (
        'carryover_expiry','expiry','cap'))
  ) THEN
    RAISE EXCEPTION 'leave balance lot migration found unallocated historical reductions';
  END IF;
  IF EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_ledger l
    WHERE l.event_type='accrual' AND l.amount>0
      AND NOT EXISTS (
        SELECT 1 FROM hr.company_leave_balance_policy p
        CROSS JOIN LATERAL jsonb_array_elements(
          CASE WHEN jsonb_typeof(p.configuration->'rules')='array'
            THEN p.configuration->'rules' ELSE '[]'::jsonb END) rule
        WHERE p.company_id=l.company_id AND p.id=l.policy_id
          AND p.version=l.policy_version
          AND rule->>'rule_id'=l.rule_id::text
          AND ((rule->'expiry'->>'mode'='none'
                AND rule->'expiry'->>'days' IS NULL)
            OR (rule->'expiry'->>'mode'='after_days'
              AND rule->'expiry'->>'days' ~ '^[1-9][0-9]{0,4}$'
              AND (rule->'expiry'->>'days')::integer BETWEEN 1 AND 36500))
      )
  ) THEN
    RAISE EXCEPTION 'leave balance lot migration found accrual without exact expiry source';
  END IF;
END
$$;

INSERT INTO hr.employee_leave_balance_lot(
  id,company_id,employee_id,leave_type,source_ledger_id,unit,
  original_amount,effective_on,expires_on)
SELECT l.id,l.company_id,l.employee_id,l.leave_type,l.id,l.unit,l.amount,
  l.effective_on,
  CASE WHEN l.event_type='accrual'
        AND rule->'expiry'->>'mode'='after_days'
    THEN l.effective_on+(rule->'expiry'->>'days')::integer
    ELSE NULL END
FROM hr.employee_leave_balance_ledger l
LEFT JOIN LATERAL (
  SELECT r.rule
  FROM hr.company_leave_balance_policy p
  CROSS JOIN LATERAL jsonb_array_elements(
    CASE WHEN jsonb_typeof(p.configuration->'rules')='array'
      THEN p.configuration->'rules' ELSE '[]'::jsonb END) r(rule)
  WHERE p.company_id=l.company_id AND p.id=l.policy_id
    AND p.version=l.policy_version AND r.rule->>'rule_id'=l.rule_id::text
) source_rule(rule) ON true
WHERE l.amount>0 AND l.event_type IN ('opening_balance','accrual','adjustment');

ALTER TABLE hr.employee_leave_balance_ledger
  ADD CONSTRAINT employee_leave_balance_ledger_allocation_target_fk
    FOREIGN KEY(company_id,employee_id,leave_type,allocation_target_lot_id)
      REFERENCES hr.employee_leave_balance_lot(
        company_id,employee_id,leave_type,id)
      DEFERRABLE INITIALLY DEFERRED;

CREATE TABLE hr.employee_leave_balance_lot_allocation (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  leave_type text NOT NULL CHECK (leave_type IN
    ('annual','sick','unpaid','personal','other')),
  reduction_ledger_id uuid NOT NULL,
  lot_id uuid NOT NULL,
  amount numeric NOT NULL CHECK (
    amount>0 AND amount=trunc(amount,6)),
  operation_id uuid NOT NULL,
  allocated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,reduction_ledger_id,lot_id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,leave_type,reduction_ledger_id)
    REFERENCES hr.employee_leave_balance_ledger(
      company_id,employee_id,leave_type,id),
  FOREIGN KEY(company_id,employee_id,leave_type,lot_id)
    REFERENCES hr.employee_leave_balance_lot(
      company_id,employee_id,leave_type,id)
);
CREATE INDEX employee_leave_balance_allocation_reduction_idx
  ON hr.employee_leave_balance_lot_allocation(
    company_id,reduction_ledger_id,lot_id);
CREATE INDEX employee_leave_balance_allocation_lot_idx
  ON hr.employee_leave_balance_lot_allocation(
    company_id,lot_id,created_at,id);

ALTER TABLE hr.employee_leave_balance_lot ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_leave_balance_lot_allocation ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_leave_balance_lot_read
  ON hr.employee_leave_balance_lot FOR SELECT USING (
    hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage'))
  );
CREATE POLICY employee_leave_balance_lot_allocation_read
  ON hr.employee_leave_balance_lot_allocation FOR SELECT USING (
    hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage'))
  );
CREATE POLICY employee_leave_balance_lot_allocation_append
  ON hr.employee_leave_balance_lot_allocation FOR INSERT WITH CHECK (
    allocated_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive')
  );

CREATE FUNCTION hr.guard_employee_leave_balance_lot_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  policy_effective_from date;
  selected_rule jsonb;
  source_policy_id uuid;
  source_policy_version integer;
  source_rule_id uuid;
  source_period_start date;
  source_period_end date;
  target_expires_on date;
  selected_expiry_mode text;
  requires_allocation boolean := false;
BEGIN
  IF NEW.event_type='adjustment' AND NEW.amount<0 THEN
    SELECT p.effective_from,rule
      INTO policy_effective_from,selected_rule
    FROM hr.company_leave_balance_policy p
    CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(p.configuration->'rules')='array'
        THEN p.configuration->'rules' ELSE '[]'::jsonb END) rule
    WHERE p.company_id=NEW.company_id AND p.leave_type=NEW.leave_type
      AND p.id=NEW.allocation_policy_id
      AND p.version=NEW.allocation_policy_version
      AND p.effective_from<=NEW.effective_on
      AND rule->>'rule_id'=NEW.allocation_rule_id::text;
    IF NOT FOUND OR NEW.allocation_policy_id IS NULL
        OR NEW.allocation_policy_version IS NULL
        OR policy_effective_from IS DISTINCT FROM (
          SELECT max(p.effective_from)
          FROM hr.company_leave_balance_policy p
          WHERE p.company_id=NEW.company_id AND p.leave_type=NEW.leave_type
            AND p.effective_from<=NEW.effective_on) THEN
      RAISE EXCEPTION 'leave balance adjustment rule unavailable'
        USING ERRCODE='P0409';
    END IF;
    selected_expiry_mode := selected_rule->'expiry'->>'mode';
    IF selected_expiry_mode IS NULL
        OR selected_expiry_mode NOT IN ('none','after_days') THEN
      RAISE EXCEPTION 'leave balance adjustment expiry rule is invalid'
        USING ERRCODE='P0409';
    END IF;
    requires_allocation := selected_expiry_mode='after_days';
  END IF;
  IF NEW.event_type IN ('carryover_expiry','expiry','cap') THEN
    requires_allocation := true;
  END IF;
  NEW.allocation_required := requires_allocation;

  IF NEW.event_type='expiry' THEN
    SELECT l.expires_on,s.policy_id,s.policy_version,s.rule_id,
      s.period_start,s.period_end
      INTO target_expires_on,source_policy_id,source_policy_version,
        source_rule_id,source_period_start,source_period_end
    FROM hr.employee_leave_balance_lot l
    JOIN hr.employee_leave_balance_ledger s
      ON s.company_id=l.company_id AND s.id=l.source_ledger_id
    WHERE l.company_id=NEW.company_id AND l.employee_id=NEW.employee_id
      AND l.leave_type=NEW.leave_type AND l.id=NEW.allocation_target_lot_id
    FOR UPDATE OF l;
    IF NOT FOUND OR target_expires_on IS DISTINCT FROM NEW.effective_on
        OR source_policy_id IS DISTINCT FROM NEW.policy_id
        OR source_policy_version IS DISTINCT FROM NEW.policy_version
        OR source_rule_id IS DISTINCT FROM NEW.rule_id
        OR source_period_start IS DISTINCT FROM NEW.period_start
        OR source_period_end IS DISTINCT FROM NEW.period_end THEN
      RAISE EXCEPTION 'leave balance expiry source mismatch'
        USING ERRCODE='P0409';
    END IF;
  END IF;

  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_lot_event() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_ledger_lot_guard
  BEFORE INSERT ON hr.employee_leave_balance_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_balance_lot_event();

CREATE FUNCTION hr.create_employee_leave_balance_lot()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  expiry_days integer;
  expiry_mode text;
  expiry_raw text;
  source_rule jsonb;
BEGIN
  IF NEW.amount>0 AND NEW.event_type IN ('opening_balance','accrual','adjustment') THEN
    IF NEW.event_type='accrual' THEN
      SELECT rule INTO source_rule
      FROM hr.company_leave_balance_policy p
      CROSS JOIN LATERAL jsonb_array_elements(
        CASE WHEN jsonb_typeof(p.configuration->'rules')='array'
          THEN p.configuration->'rules' ELSE '[]'::jsonb END) rule
      WHERE p.company_id=NEW.company_id AND p.id=NEW.policy_id
        AND p.version=NEW.policy_version
        AND rule->>'rule_id'=NEW.rule_id::text;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'leave balance accrual rule unavailable'
          USING ERRCODE='P0409';
      END IF;
      expiry_mode := source_rule->'expiry'->>'mode';
      expiry_raw := source_rule->'expiry'->>'days';
      IF expiry_mode='after_days' AND expiry_raw ~ '^[1-9][0-9]{0,4}$'
          AND expiry_raw::integer BETWEEN 1 AND 36500 THEN
        expiry_days := expiry_raw::integer;
      ELSIF expiry_mode='none' AND expiry_raw IS NULL THEN
        expiry_days := NULL;
      ELSE
        RAISE EXCEPTION 'leave balance accrual expiry is invalid'
          USING ERRCODE='P0409';
      END IF;
    END IF;
    INSERT INTO hr.employee_leave_balance_lot(
      id,company_id,employee_id,leave_type,source_ledger_id,unit,
      original_amount,effective_on,expires_on)
    VALUES(NEW.id,NEW.company_id,NEW.employee_id,NEW.leave_type,NEW.id,
      NEW.unit,NEW.amount,NEW.effective_on,
      CASE WHEN expiry_days IS NULL THEN NULL
        ELSE NEW.effective_on+expiry_days END);
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.create_employee_leave_balance_lot() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_lot_auto_create
  AFTER INSERT ON hr.employee_leave_balance_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.create_employee_leave_balance_lot();

CREATE FUNCTION hr.guard_employee_leave_balance_lot_allocation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  reduction_event text;
  reduction_amount numeric;
  reduction_unit text;
  reduction_effective_on date;
  reduction_operation uuid;
  reduction_required boolean;
  reduction_target_lot_id uuid;
  lot_unit text;
  lot_amount numeric;
  lot_effective_on date;
  lot_expires_on date;
  lot_source_event text;
  allocated numeric;
  older_available boolean;
BEGIN
  IF NEW.allocated_by IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(
        current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'leave balance allocation actor or operation mismatch'
      USING ERRCODE='P0409';
  END IF;
  IF NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
      OR NOT hr.attendance_employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'leave balance allocation access denied'
      USING ERRCODE='42501';
  END IF;
  SELECT event_type,amount,unit,effective_on,operation_id,allocation_required,
    allocation_target_lot_id
    INTO reduction_event,reduction_amount,reduction_unit,
      reduction_effective_on,reduction_operation,reduction_required,
      reduction_target_lot_id
  FROM hr.employee_leave_balance_ledger
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
    AND leave_type=NEW.leave_type AND id=NEW.reduction_ledger_id
  FOR UPDATE;
  IF NOT FOUND OR reduction_amount>=0
      OR reduction_event NOT IN ('adjustment','carryover_expiry','expiry','cap')
      OR reduction_operation IS DISTINCT FROM NEW.operation_id THEN
    RAISE EXCEPTION 'leave balance reduction unavailable' USING ERRCODE='P0409';
  END IF;
  SELECT l.unit,l.original_amount,l.effective_on,l.expires_on,s.event_type
    INTO lot_unit,lot_amount,lot_effective_on,lot_expires_on,lot_source_event
  FROM hr.employee_leave_balance_lot l
  JOIN hr.employee_leave_balance_ledger s
    ON s.company_id=l.company_id AND s.id=l.source_ledger_id
  WHERE l.company_id=NEW.company_id AND l.employee_id=NEW.employee_id
    AND l.leave_type=NEW.leave_type AND l.id=NEW.lot_id
  FOR UPDATE;
  IF NOT FOUND OR reduction_unit<>lot_unit
      OR lot_effective_on>reduction_effective_on THEN
    RAISE EXCEPTION 'leave balance lot unavailable' USING ERRCODE='P0409';
  END IF;
  IF reduction_event='expiry' AND
      (NEW.lot_id IS DISTINCT FROM reduction_target_lot_id OR
        lot_expires_on IS DISTINCT FROM reduction_effective_on OR
        lot_source_event IS DISTINCT FROM 'accrual') THEN
    RAISE EXCEPTION 'leave balance expiry target mismatch' USING ERRCODE='P0409';
  END IF;
  IF reduction_event='carryover_expiry'
      AND lot_source_event IS DISTINCT FROM 'accrual' THEN
    RAISE EXCEPTION 'carryover target source is unresolved' USING ERRCODE='P0409';
  END IF;
  IF reduction_event='adjustment' AND reduction_required AND
      (lot_expires_on IS NOT NULL AND
        lot_expires_on<=reduction_effective_on) THEN
    RAISE EXCEPTION 'leave balance adjustment target is expired or ineligible'
      USING ERRCODE='P0409';
  END IF;
  IF reduction_event IN ('carryover_expiry','cap') OR
      (reduction_event='adjustment' AND NOT reduction_required) THEN
    IF lot_expires_on IS NOT NULL AND lot_expires_on<=reduction_effective_on THEN
      RAISE EXCEPTION 'expired lot must be reduced by its own expiry'
        USING ERRCODE='P0409';
    END IF;
    SELECT EXISTS (
      SELECT 1 FROM hr.employee_leave_balance_lot older
      WHERE older.company_id=NEW.company_id AND older.employee_id=NEW.employee_id
        AND older.leave_type=NEW.leave_type
        AND (older.effective_on,older.id)<(lot_effective_on,NEW.lot_id)
        AND older.effective_on<=reduction_effective_on
        AND (older.expires_on IS NULL OR
          older.expires_on>reduction_effective_on)
        AND older.original_amount>COALESCE((
          SELECT sum(previous.amount)
          FROM hr.employee_leave_balance_lot_allocation previous
          JOIN hr.employee_leave_balance_ledger previous_reduction
            ON previous_reduction.company_id=previous.company_id
              AND previous_reduction.id=previous.reduction_ledger_id
          WHERE previous.company_id=older.company_id
            AND previous.lot_id=older.id
            AND previous_reduction.effective_on<=reduction_effective_on),0)
        AND (reduction_event<>'carryover_expiry' OR EXISTS (
          SELECT 1 FROM hr.employee_leave_balance_ledger older_source
          WHERE older_source.company_id=older.company_id
            AND older_source.id=older.source_ledger_id
            AND older_source.event_type='accrual'))
    ) INTO older_available;
    IF older_available THEN
      RAISE EXCEPTION 'leave balance reduction is not oldest-first'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  SELECT COALESCE(sum(a.amount),0) INTO allocated
  FROM hr.employee_leave_balance_lot_allocation a
  WHERE a.company_id=NEW.company_id AND a.lot_id=NEW.lot_id;
  IF allocated+NEW.amount>lot_amount THEN
    RAISE EXCEPTION 'leave balance lot is over-allocated' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_lot_allocation()
  FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_lot_allocation_guard
  BEFORE INSERT ON hr.employee_leave_balance_lot_allocation
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_balance_lot_allocation();

CREATE FUNCTION hr.guard_employee_leave_balance_allocation_checkpoint()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  total_allocated numeric;
BEGIN
  IF NEW.amount<0 AND NEW.event_type IN (
      'adjustment','carryover_expiry','expiry','cap') THEN
    SELECT COALESCE(sum(a.amount),0) INTO total_allocated
    FROM hr.employee_leave_balance_lot_allocation a
    WHERE a.company_id=NEW.company_id
      AND a.reduction_ledger_id=NEW.id;
    IF NEW.event_type IN ('carryover_expiry','expiry','cap')
        OR NEW.allocation_required THEN
      IF total_allocated<>-NEW.amount THEN
        RAISE EXCEPTION 'leave balance allocation total mismatch'
          USING ERRCODE='P0409';
      END IF;
    ELSE
      IF total_allocated<>LEAST(-NEW.amount,
          COALESCE((
            SELECT sum(l.original_amount-COALESCE(prior.amount,0))
            FROM hr.employee_leave_balance_lot l
            LEFT JOIN LATERAL (
              SELECT sum(a.amount) AS amount
              FROM hr.employee_leave_balance_lot_allocation a
              JOIN hr.employee_leave_balance_ledger r
                ON r.company_id=a.company_id AND r.id=a.reduction_ledger_id
              WHERE a.company_id=l.company_id AND a.lot_id=l.id
                AND r.ledger_version<NEW.ledger_version
                AND r.effective_on<=NEW.effective_on
            ) prior ON true
            WHERE l.company_id=NEW.company_id AND l.employee_id=NEW.employee_id
              AND l.leave_type=NEW.leave_type
              AND l.effective_on<=NEW.effective_on
              AND (l.expires_on IS NULL OR l.expires_on>NEW.effective_on)
          ),0)) THEN
        RAISE EXCEPTION 'leave balance adjustment allocation total mismatch'
          USING ERRCODE='P0409';
      END IF;
    END IF;
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_allocation_checkpoint()
  FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_leave_balance_lot_allocation_checkpoint
  AFTER INSERT ON hr.employee_leave_balance_ledger
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION
    hr.guard_employee_leave_balance_allocation_checkpoint();

CREATE FUNCTION hr.reject_employee_leave_balance_lot_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'leave balance lot history is append only' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.reject_employee_leave_balance_lot_mutation() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_lot_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_leave_balance_lot
  FOR EACH ROW EXECUTE FUNCTION hr.reject_employee_leave_balance_lot_mutation();
CREATE TRIGGER employee_leave_balance_lot_allocation_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_leave_balance_lot_allocation
  FOR EACH ROW EXECUTE FUNCTION hr.reject_employee_leave_balance_lot_mutation();

REVOKE UPDATE,DELETE ON hr.employee_leave_balance_lot,
  hr.employee_leave_balance_lot_allocation FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT ON hr.employee_leave_balance_lot TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_balance_lot_allocation TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_leave_balance_lot, hr.employee_leave_balance_lot_allocation FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT ON hr.employee_leave_balance_lot TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_balance_lot_allocation TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_leave_balance_lot, hr.employee_leave_balance_lot_allocation FROM hr_dev_api';
  END IF;
END
$$;
