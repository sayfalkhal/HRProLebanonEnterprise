-- T051. Existing leave, consumption and balance history remains in place.
ALTER TABLE hr.employee_leave
  DROP CONSTRAINT employee_leave_status_check,
  ADD CONSTRAINT employee_leave_status_check
    CHECK (status IN ('pending','approved','rejected','cancelled'));

ALTER TABLE hr.employee_leave_history
  DROP CONSTRAINT employee_leave_history_previous_status_check,
  DROP CONSTRAINT employee_leave_history_new_status_check,
  ADD COLUMN approval_balance_consumption boolean,
  ADD COLUMN cancellation_operation_id uuid,
  ADD COLUMN cancellation_effective_on date,
  ADD COLUMN cancellation_reason_ciphertext bytea,
  ADD CONSTRAINT employee_leave_history_previous_status_check
    CHECK (previous_status IS NULL OR previous_status IN
      ('pending','approved','rejected','cancelled')),
  ADD CONSTRAINT employee_leave_history_new_status_check
    CHECK (new_status IN ('pending','approved','rejected','cancelled')),
  ADD CONSTRAINT employee_leave_history_approval_marker_check
    CHECK (approval_balance_consumption IS NULL OR
      (previous_status IS NOT DISTINCT FROM 'pending' AND new_status='approved')),
  ADD CONSTRAINT employee_leave_history_cancellation_metadata_check
    CHECK (
      (new_status='cancelled'
        AND previous_status IS NOT DISTINCT FROM 'approved'
        AND cancellation_operation_id IS NOT NULL
        AND cancellation_effective_on IS NOT NULL
        AND cancellation_reason_ciphertext IS NOT NULL
        AND octet_length(cancellation_reason_ciphertext) BETWEEN 32 AND 16384)
      OR (new_status<>'cancelled'
        AND cancellation_operation_id IS NULL
        AND cancellation_effective_on IS NULL
        AND cancellation_reason_ciphertext IS NULL)
    );
CREATE UNIQUE INDEX employee_leave_history_one_cancellation_idx
  ON hr.employee_leave_history(company_id,leave_id)
  WHERE new_status='cancelled';
CREATE UNIQUE INDEX employee_leave_history_cancellation_operation_idx
  ON hr.employee_leave_history(company_id,user_id,cancellation_operation_id)
  WHERE cancellation_operation_id IS NOT NULL;

-- The original named-by-PostgreSQL row check also lists the permitted event
-- shapes. Find it by the characteristics that distinguish it from the other
-- 112 checks, and preserve those shapes when adding the compensating event.
DO $$
DECLARE original_shape name;
BEGIN
  SELECT conname INTO STRICT original_shape
  FROM pg_constraint
  WHERE conrelid='hr.employee_leave_balance_ledger'::regclass AND contype='c'
    AND pg_get_constraintdef(oid) LIKE '%event_type%opening_balance%source_ciphertext%';
  EXECUTE format(
    'ALTER TABLE hr.employee_leave_balance_ledger DROP CONSTRAINT %I',
    original_shape);
END
$$;
ALTER TABLE hr.employee_leave_balance_ledger
  DROP CONSTRAINT employee_leave_balance_ledger_event_type_check,
  DROP CONSTRAINT employee_leave_balance_ledger_amount_check,
  ADD COLUMN reverses_ledger_id uuid,
  ADD COLUMN consumption_reversal_id uuid,
  ADD CONSTRAINT employee_leave_balance_ledger_event_type_check
    CHECK (event_type IN ('opening_balance','adjustment','accrual',
      'carryover_expiry','expiry','cap','leave_reversal')),
  ADD CONSTRAINT employee_leave_balance_ledger_amount_check
    CHECK (amount=trunc(amount,6) AND (amount<>0 OR event_type='leave_reversal')),
  ADD CONSTRAINT employee_leave_balance_ledger_reversal_references_check
    CHECK ((reverses_ledger_id IS NOT NULL)=(event_type='leave_reversal')
      AND (consumption_reversal_id IS NOT NULL)=(event_type='leave_reversal')),
  ADD CONSTRAINT employee_leave_balance_ledger_event_shape_check CHECK (
    (event_type='opening_balance' AND amount>0 AND policy_id IS NULL
      AND period_start IS NULL AND source_ciphertext IS NOT NULL
      AND reason_ciphertext IS NOT NULL)
    OR (event_type='adjustment' AND policy_id IS NULL
      AND period_start IS NULL AND source_ciphertext IS NOT NULL
      AND reason_ciphertext IS NOT NULL)
    OR (event_type='accrual' AND amount>0 AND policy_id IS NOT NULL
      AND period_start IS NOT NULL AND rule_id IS NOT NULL)
    OR (event_type IN ('carryover_expiry','expiry','cap') AND amount<0
      AND policy_id IS NOT NULL AND period_start IS NOT NULL)
    OR (event_type='leave_reversal' AND amount>=0 AND amount<'Infinity'::numeric
      AND policy_id IS NULL AND period_start IS NULL AND rule_id IS NULL
      AND NOT allocation_required)
  ),
  ADD CONSTRAINT employee_leave_balance_ledger_reverses_debit_fk
    FOREIGN KEY(company_id,employee_id,leave_type,reverses_ledger_id)
      REFERENCES hr.employee_leave_balance_ledger(company_id,employee_id,leave_type,id),
  ADD CONSTRAINT employee_leave_balance_ledger_consumption_reversal_fk
    FOREIGN KEY(company_id,consumption_reversal_id)
      REFERENCES hr.employee_leave_consumption_ledger(company_id,id);

CREATE UNIQUE INDEX employee_leave_balance_one_reversal_idx
  ON hr.employee_leave_balance_ledger(company_id,reverses_ledger_id)
  WHERE reverses_ledger_id IS NOT NULL;
CREATE UNIQUE INDEX employee_leave_balance_one_consumption_reversal_idx
  ON hr.employee_leave_balance_ledger(company_id,consumption_reversal_id)
  WHERE consumption_reversal_id IS NOT NULL;

CREATE TABLE hr.employee_leave_balance_debit_link (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  leave_type text NOT NULL,
  leave_id uuid NOT NULL,
  consumption_id uuid NOT NULL,
  debit_ledger_id uuid NOT NULL,
  linked_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,leave_id),
  UNIQUE(company_id,consumption_id),
  UNIQUE(company_id,debit_ledger_id),
  FOREIGN KEY(company_id,employee_id,leave_id)
    REFERENCES hr.employee_leave(company_id,employee_id,id),
  FOREIGN KEY(company_id,consumption_id)
    REFERENCES hr.employee_leave_consumption_ledger(company_id,id),
  FOREIGN KEY(company_id,employee_id,leave_type,debit_ledger_id)
    REFERENCES hr.employee_leave_balance_ledger(company_id,employee_id,leave_type,id)
);

-- T050 used separate receipt IDs for the decision, debit and consumption.
-- The completed decision receipt identifies BOTH accounting entries, through
-- the consumption ID and exact employee ledger version. Do not infer a link
-- from just date/amount, or change old ledger records. Ambiguous or missing
-- evidence leaves the source unlinked and cancellation fails closed.
WITH candidates AS (
  SELECT DISTINCT l.company_id,l.employee_id,l.leave_type,l.id AS leave_id,
    c.id AS consumption_id,d.id AS debit_ledger_id
  FROM hr.employee_leave_consumption_ledger c
  JOIN hr.employee_leave l
    ON (l.company_id,l.employee_id,l.id)=(c.company_id,c.employee_id,c.leave_id)
  JOIN hr.operation_receipt receipt
    ON receipt.company_id=l.company_id AND receipt.user_id=c.created_by
    AND receipt.permission='employee.manage'
    AND lower(receipt.response->>'id')=l.id::text
    AND receipt.response->>'status'='approved'
    AND receipt.response->>'version'=l.version::text
    AND lower(receipt.response->>'consumption_id')=c.id::text
  JOIN hr.employee_leave_balance_ledger d
    ON (d.company_id,d.employee_id,d.leave_type)=
      (l.company_id,l.employee_id,l.leave_type)
    AND d.ledger_version::text=receipt.response->>'balance_ledger_version'
    AND d.event_type='adjustment' AND d.amount=-c.amount
    AND d.unit=c.unit AND d.effective_on=c.effective_on AND d.created_by=c.created_by
    AND d.created_at=c.created_at AND c.created_at=receipt.received_at
  JOIN hr.operation_receipt debit_receipt
    ON (debit_receipt.company_id,debit_receipt.user_id,debit_receipt.operation_id)
      =(d.company_id,d.created_by,d.operation_id)
    AND lower(debit_receipt.response#>>'{entry,id}')=d.id::text
    AND debit_receipt.response#>>'{entry,event_type}'='adjustment'
  JOIN hr.operation_receipt consumption_receipt
    ON (consumption_receipt.company_id,consumption_receipt.user_id,
      consumption_receipt.operation_id)=(c.company_id,c.created_by,c.operation_id)
    AND lower(consumption_receipt.response->>'id')=c.id::text
    AND consumption_receipt.response->>'event_type'='consumption'
  WHERE c.event_type='consumption' AND l.status='approved'
), unique_candidates AS (
  SELECT candidates.*,
    count(*) OVER (PARTITION BY company_id,leave_id) AS leave_matches,
    count(*) OVER (PARTITION BY company_id,consumption_id) AS consumption_matches,
    count(*) OVER (PARTITION BY company_id,debit_ledger_id) AS debit_matches
  FROM candidates
)
INSERT INTO hr.employee_leave_balance_debit_link(
  company_id,employee_id,leave_type,leave_id,consumption_id,debit_ledger_id)
SELECT company_id,employee_id,leave_type,leave_id,consumption_id,debit_ledger_id
FROM unique_candidates
WHERE leave_matches=1 AND consumption_matches=1 AND debit_matches=1;

CREATE TABLE hr.employee_leave_balance_lot_allocation_reversal (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  leave_type text NOT NULL,
  original_allocation_id uuid NOT NULL
    REFERENCES hr.employee_leave_balance_lot_allocation(id),
  reversal_ledger_id uuid NOT NULL,
  lot_id uuid NOT NULL,
  amount numeric NOT NULL CHECK (amount>0 AND amount=trunc(amount,6)),
  restored_amount numeric NOT NULL CHECK (restored_amount IN (0,amount)),
  operation_id uuid NOT NULL,
  allocated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,original_allocation_id),
  UNIQUE(company_id,reversal_ledger_id,lot_id),
  FOREIGN KEY(company_id,employee_id,leave_type,reversal_ledger_id)
    REFERENCES hr.employee_leave_balance_ledger(company_id,employee_id,leave_type,id),
  FOREIGN KEY(company_id,employee_id,leave_type,lot_id)
    REFERENCES hr.employee_leave_balance_lot(company_id,employee_id,leave_type,id)
);
CREATE INDEX employee_leave_balance_allocation_reversal_lot_idx
  ON hr.employee_leave_balance_lot_allocation_reversal(company_id,lot_id);

ALTER TABLE hr.employee_leave_balance_debit_link ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_leave_balance_lot_allocation_reversal ENABLE ROW LEVEL SECURITY;

CREATE POLICY employee_leave_balance_debit_link_read
  ON hr.employee_leave_balance_debit_link FOR SELECT USING (
    hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage'))
  );
CREATE POLICY employee_leave_balance_debit_link_append
  ON hr.employee_leave_balance_debit_link FOR INSERT WITH CHECK (
    hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
  );
CREATE POLICY employee_leave_balance_allocation_reversal_read
  ON hr.employee_leave_balance_lot_allocation_reversal FOR SELECT USING (
    hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage'))
  );
CREATE POLICY employee_leave_balance_allocation_reversal_append
  ON hr.employee_leave_balance_lot_allocation_reversal FOR INSERT WITH CHECK (
    allocated_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
  );

-- Ledger ID is the date/version provenance of each delta. Preserve the
-- original reductions and include only the amount that can actually return
-- to its original lot. SECURITY INVOKER preserves both underlying RLS scopes.
CREATE VIEW hr.employee_leave_balance_lot_allocation_net
  WITH (security_invoker=true) AS
SELECT company_id,employee_id,leave_type,lot_id,reduction_ledger_id AS ledger_id,amount
FROM hr.employee_leave_balance_lot_allocation
UNION ALL
SELECT company_id,employee_id,leave_type,lot_id,reversal_ledger_id,-restored_amount
FROM hr.employee_leave_balance_lot_allocation_reversal
WHERE restored_amount>0;

CREATE FUNCTION hr.guard_employee_leave_lifecycle()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.status='cancelled' THEN
      RAISE EXCEPTION 'leave cancellation requires an approved request'
        USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;

  IF (NEW.id,NEW.company_id,NEW.employee_id,NEW.leave_type,NEW.starts_on,
      NEW.ends_on,NEW.payload_ciphertext,NEW.created_by,NEW.created_at)
      IS DISTINCT FROM
      (OLD.id,OLD.company_id,OLD.employee_id,OLD.leave_type,OLD.starts_on,
        OLD.ends_on,OLD.payload_ciphertext,OLD.created_by,OLD.created_at)
      OR NEW.version<>OLD.version+1
      OR NOT (
        (OLD.status='pending' AND NEW.status IN ('approved','rejected'))
        OR (OLD.status='approved' AND NEW.status='cancelled')
      ) THEN
    RAISE EXCEPTION 'invalid leave transition or changed request facts'
      USING ERRCODE='P0409';
  END IF;

  IF NEW.status='cancelled' THEN
    IF NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
        OR NOT hr.employee_has_access(
          NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
      RAISE EXCEPTION 'leave cancellation access denied' USING ERRCODE='42501';
    END IF;
    IF NULLIF(current_setting('hr.operation_id',true),'') IS NULL THEN
      RAISE EXCEPTION 'leave cancellation requires an authenticated operation'
        USING ERRCODE='P0409';
    END IF;

    -- Keep the attendance then payroll lock order already used by approval.
    -- Read payroll runs without taking their row locks: migration 160's
    -- payroll writers may already hold a run row when requesting this lock.
    PERFORM pg_advisory_xact_lock(hashtextextended(NEW.company_id::text,0));
    IF EXISTS (
      SELECT 1 FROM hr.attendance_period p
      JOIN LATERAL (
        SELECT e.event FROM hr.attendance_period_event e
        WHERE e.company_id=p.company_id AND e.period_id=p.id
        ORDER BY e.sequence DESC LIMIT 1
      ) latest ON true
      WHERE p.company_id=NEW.company_id
        AND p.starts_on<=OLD.ends_on AND p.ends_on>=OLD.starts_on
        AND latest.event='closed'
    ) THEN
      RAISE EXCEPTION 'leave cancellation overlaps a closed attendance period'
        USING ERRCODE='P0409';
    END IF;
    PERFORM pg_advisory_xact_lock(160048,hashtext(NEW.company_id::text));
    IF EXISTS (
      SELECT 1 FROM hr.payroll_period p
      JOIN hr.payroll_run r ON r.company_id=p.company_id AND r.period_id=p.id
      WHERE p.company_id=NEW.company_id
        AND p.starts_on<=OLD.ends_on AND p.ends_on>=OLD.starts_on
        AND r.status IN ('locked','paid','accounting_exported')
    ) THEN
      RAISE EXCEPTION 'leave cancellation overlaps a closed payroll period'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_lifecycle() FROM PUBLIC;
CREATE TRIGGER employee_leave_lifecycle_guard
  BEFORE INSERT OR UPDATE ON hr.employee_leave
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_lifecycle();

CREATE FUNCTION hr.guard_employee_leave_reversal_history()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.approval_balance_consumption IS NOT NULL OR NEW.new_status='cancelled' THEN
    IF NEW.user_id IS DISTINCT FROM hr.actor_id()
        OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
        OR NOT hr.employee_has_access(
          NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
      RAISE EXCEPTION 'leave accounting history access denied' USING ERRCODE='42501';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM hr.employee_leave l
      WHERE (l.company_id,l.employee_id,l.id)=(NEW.company_id,NEW.employee_id,NEW.leave_id)
        AND l.status=NEW.new_status AND l.version=NEW.version
    ) OR EXISTS (
      SELECT 1 FROM hr.employee_leave_history h
      WHERE (h.company_id,h.employee_id,h.leave_id)=
        (NEW.company_id,NEW.employee_id,NEW.leave_id)
        AND h.version=NEW.version AND h.new_status=NEW.new_status
    ) THEN
      RAISE EXCEPTION 'leave accounting history does not match its transition'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  IF NEW.new_status='cancelled' THEN
    IF NEW.cancellation_operation_id IS DISTINCT FROM
        NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
      RAISE EXCEPTION 'leave cancellation history operation mismatch'
        USING ERRCODE='P0409';
    END IF;

    PERFORM pg_advisory_xact_lock(160048,hashtext(NEW.company_id::text));
    IF EXISTS (
      SELECT 1 FROM hr.payroll_period p
      JOIN hr.payroll_run r ON r.company_id=p.company_id AND r.period_id=p.id
      WHERE p.company_id=NEW.company_id
        AND NEW.cancellation_effective_on BETWEEN p.starts_on AND p.ends_on
        AND r.status IN ('locked','paid','accounting_exported')
    ) THEN
      RAISE EXCEPTION 'leave cancellation date falls in a closed payroll period'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_reversal_history() FROM PUBLIC;
CREATE TRIGGER employee_leave_reversal_history_guard
  BEFORE INSERT ON hr.employee_leave_history
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_reversal_history();

CREATE FUNCTION hr.guard_employee_leave_balance_debit_link()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
      OR NOT hr.attendance_employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'leave debit link access denied' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM hr.employee_leave l
    JOIN hr.employee_leave_history h
      ON (h.company_id,h.employee_id,h.leave_id)=(l.company_id,l.employee_id,l.id)
      AND h.version=l.version AND h.new_status='approved'
      AND h.approval_balance_consumption IS TRUE AND h.user_id=hr.actor_id()
    JOIN hr.employee_leave_consumption_ledger c
      ON (c.company_id,c.employee_id,c.leave_id)=(l.company_id,l.employee_id,l.id)
      AND c.id=NEW.consumption_id AND c.event_type='consumption'
      AND c.created_by=h.user_id AND c.created_at=h.occurred_at
    JOIN hr.employee_leave_balance_ledger d
      ON (d.company_id,d.employee_id,d.leave_type)=(l.company_id,l.employee_id,l.leave_type)
      AND d.id=NEW.debit_ledger_id AND d.event_type='adjustment'
      AND d.amount=-c.amount AND d.unit=c.unit AND d.effective_on=c.effective_on
      AND d.created_by=h.user_id AND d.created_at=c.created_at
    WHERE (l.company_id,l.employee_id,l.id,l.leave_type)=
      (NEW.company_id,NEW.employee_id,NEW.leave_id,NEW.leave_type)
      AND l.status='approved' AND c.created_at=now()
  ) THEN
    RAISE EXCEPTION 'leave debit link does not match the approved accounting entries'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_debit_link() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_debit_link_guard
  BEFORE INSERT ON hr.employee_leave_balance_debit_link
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_balance_debit_link();

CREATE FUNCTION hr.guard_employee_leave_consumption_reversal()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.event_type='reversal' AND NOT EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_debit_link d
    JOIN hr.employee_leave_history h
      ON (h.company_id,h.employee_id,h.leave_id)=(d.company_id,d.employee_id,d.leave_id)
      AND h.new_status='cancelled' AND h.cancellation_operation_id=NEW.operation_id
      AND h.cancellation_effective_on=NEW.effective_on AND h.user_id=NEW.created_by
    WHERE (d.company_id,d.employee_id,d.leave_id,d.consumption_id)=
      (NEW.company_id,NEW.employee_id,NEW.leave_id,NEW.reverses_id)
  ) THEN
    RAISE EXCEPTION 'leave consumption reversal requires its debit and cancellation'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_consumption_reversal() FROM PUBLIC;
CREATE TRIGGER employee_leave_consumption_reversal_guard
  BEFORE INSERT ON hr.employee_leave_consumption_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_consumption_reversal();

CREATE FUNCTION hr.guard_employee_leave_balance_reversal()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  debit hr.employee_leave_balance_ledger%ROWTYPE;
BEGIN
  IF NEW.event_type<>'leave_reversal' THEN RETURN NEW; END IF;

  SELECT d.* INTO debit
  FROM hr.employee_leave_balance_debit_link source
  JOIN hr.employee_leave_balance_ledger d
    ON (d.company_id,d.employee_id,d.leave_type,d.id)=
      (source.company_id,source.employee_id,source.leave_type,source.debit_ledger_id)
  JOIN hr.employee_leave_consumption_ledger r
    ON (r.company_id,r.employee_id,r.leave_id)=(source.company_id,source.employee_id,source.leave_id)
    AND r.reverses_id=source.consumption_id AND r.event_type='reversal'
    AND r.id=NEW.consumption_reversal_id
    AND r.operation_id=NEW.operation_id AND r.created_by=NEW.created_by
    AND r.effective_on=NEW.effective_on AND r.unit=NEW.unit
  WHERE (d.company_id,d.employee_id,d.leave_type,d.id)=
    (NEW.company_id,NEW.employee_id,NEW.leave_type,NEW.reverses_ledger_id)
  FOR UPDATE OF d;
  IF NOT FOUND OR NEW.amount>-debit.amount OR EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_ledger prior
    WHERE (prior.company_id,prior.employee_id,prior.leave_type)=
      (NEW.company_id,NEW.employee_id,NEW.leave_type)
      AND prior.effective_on>NEW.effective_on
  ) THEN
    RAISE EXCEPTION 'leave balance reversal does not match its debit or dates'
      USING ERRCODE='P0409';
  END IF;

  -- A posted carryover reset may already have disposed of the unused grant.
  -- The F28 carryover reconciliation must resolve that case explicitly.
  IF EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_ledger reset
    WHERE (reset.company_id,reset.employee_id,reset.leave_type)=
      (NEW.company_id,NEW.employee_id,NEW.leave_type)
      AND reset.event_type='carryover_expiry'
      AND reset.ledger_version>debit.ledger_version
      AND reset.effective_on<=NEW.effective_on
  ) AND EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_lot_allocation a
    JOIN hr.employee_leave_balance_lot lot
      ON lot.company_id=a.company_id AND lot.id=a.lot_id
    JOIN hr.employee_leave_balance_ledger grant_entry
      ON grant_entry.company_id=a.company_id AND grant_entry.id=a.lot_id
      AND grant_entry.event_type='accrual'
    WHERE a.company_id=debit.company_id AND a.reduction_ledger_id=debit.id
      AND (lot.expires_on IS NULL OR lot.expires_on>NEW.effective_on)
  ) THEN
    RAISE EXCEPTION 'leave reversal crosses an unresolved carryover reset'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_reversal() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_ledger_reversal_guard
  BEFORE INSERT ON hr.employee_leave_balance_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_balance_reversal();

CREATE FUNCTION hr.guard_employee_leave_balance_allocation_reversal()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.allocated_by IS DISTINCT FROM hr.actor_id()
      OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
      OR NOT hr.attendance_employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'leave allocation reversal access denied' USING ERRCODE='42501';
  END IF;
  IF NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR NOT EXISTS (
        SELECT 1 FROM hr.employee_leave_balance_lot_allocation a
        JOIN hr.employee_leave_balance_lot l
          ON (l.company_id,l.employee_id,l.leave_type,l.id)=
            (a.company_id,a.employee_id,a.leave_type,a.lot_id)
        JOIN hr.employee_leave_balance_ledger r
          ON (r.company_id,r.employee_id,r.leave_type)=
            (a.company_id,a.employee_id,a.leave_type)
          AND r.reverses_ledger_id=a.reduction_ledger_id
          AND r.id=NEW.reversal_ledger_id AND r.event_type='leave_reversal'
          AND r.created_by=NEW.allocated_by AND r.operation_id=NEW.operation_id
        WHERE (a.company_id,a.employee_id,a.leave_type,a.id,a.lot_id)=
          (NEW.company_id,NEW.employee_id,NEW.leave_type,NEW.original_allocation_id,NEW.lot_id)
          AND NEW.amount=a.amount
          AND NEW.restored_amount=CASE
            WHEN l.expires_on<=r.effective_on THEN 0 ELSE a.amount END
      ) THEN
    RAISE EXCEPTION 'leave allocation reversal does not match its original lot'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_allocation_reversal() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_allocation_reversal_guard
  BEFORE INSERT ON hr.employee_leave_balance_lot_allocation_reversal
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_balance_allocation_reversal();

-- The ledger was intentionally absent for a T050 zero quantity. Require
-- approval evidence instead of treating every pre-ledger approval as zero.
CREATE FUNCTION hr.leave_approval_is_non_consuming(
  p_company uuid,p_employee uuid,p_leave uuid,p_approved_version integer
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT (hr.employee_has_access(p_company,p_employee,'employee.manage')
    AND hr.employee_has_access(p_company,p_employee,'employee.read_sensitive')) THEN
    RETURN false;
  END IF;
  RETURN EXISTS (
    SELECT 1 FROM hr.employee_leave_history h
    WHERE (h.company_id,h.employee_id,h.leave_id,h.version)=
      (p_company,p_employee,p_leave,p_approved_version)
      AND h.previous_status='pending' AND h.new_status='approved'
      AND (h.approval_balance_consumption IS FALSE OR (
        h.approval_balance_consumption IS NULL AND EXISTS (
          SELECT 1 FROM hr.operation_receipt receipt
          WHERE receipt.company_id=h.company_id AND receipt.user_id=h.user_id
            AND receipt.permission='employee.manage'
            AND receipt.received_at=h.occurred_at
            AND lower(receipt.response->>'id')=h.leave_id::text
            AND receipt.response->>'status'='approved'
            AND receipt.response->>'version'=h.version::text
            AND receipt.response#>>'{consumption_preview,quantity}' ~ '^0(\.0+)?$'
            AND NOT (receipt.response ?| ARRAY['consumption_id','balance_ledger_version'])
        )
      ))
  );
END
$$;
REVOKE ALL ON FUNCTION hr.leave_approval_is_non_consuming(uuid,uuid,uuid,integer)
  FROM PUBLIC;

CREATE FUNCTION hr.check_employee_leave_accounting_transition()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  source_id uuid;
  consumption_marked boolean;
  history_operation uuid;
  history_date date;
  history_actor uuid;
BEGIN
  SELECT c.id INTO source_id
  FROM hr.employee_leave_consumption_ledger c
  WHERE (c.company_id,c.employee_id,c.leave_id)=(NEW.company_id,NEW.employee_id,NEW.id)
    AND c.event_type='consumption';

  IF NEW.status='approved' THEN
    SELECT h.approval_balance_consumption INTO consumption_marked
    FROM hr.employee_leave_history h
    WHERE (h.company_id,h.employee_id,h.leave_id,h.version)=
      (NEW.company_id,NEW.employee_id,NEW.id,NEW.version)
      AND h.previous_status='pending' AND h.new_status='approved';
    IF consumption_marked IS DISTINCT FROM (source_id IS NOT NULL) THEN
      RAISE EXCEPTION 'leave approval requires its explicit accounting status'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    SELECT h.cancellation_operation_id,h.cancellation_effective_on,h.user_id
      INTO history_operation,history_date,history_actor
    FROM hr.employee_leave_history h
    WHERE (h.company_id,h.employee_id,h.leave_id,h.version)=
      (NEW.company_id,NEW.employee_id,NEW.id,NEW.version)
      AND h.previous_status='approved' AND h.new_status='cancelled';
    IF NOT FOUND THEN
      RAISE EXCEPTION 'leave cancellation has no matching status history'
        USING ERRCODE='P0409';
    END IF;

    IF source_id IS NULL THEN
      IF NOT hr.leave_approval_is_non_consuming(NEW.company_id,NEW.employee_id,NEW.id,OLD.version)
          OR EXISTS (
            SELECT 1 FROM hr.employee_leave_balance_debit_link d
            WHERE (d.company_id,d.employee_id,d.leave_id)=(NEW.company_id,NEW.employee_id,NEW.id)
          ) THEN
        RAISE EXCEPTION 'leave cancellation has no proven original accounting status'
          USING ERRCODE='P0409';
      END IF;
    ELSIF NOT EXISTS (
      SELECT 1 FROM hr.employee_leave_consumption_ledger r
      JOIN hr.employee_leave_balance_ledger b
        ON b.company_id=r.company_id AND b.consumption_reversal_id=r.id
        AND b.event_type='leave_reversal'
      WHERE (r.company_id,r.employee_id,r.leave_id)=(NEW.company_id,NEW.employee_id,NEW.id)
        AND r.event_type='reversal' AND r.reverses_id=source_id
        AND r.operation_id=history_operation AND r.effective_on=history_date
        AND r.created_by=history_actor
    ) THEN
      RAISE EXCEPTION 'leave cancellation requires both accounting reversals'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.check_employee_leave_accounting_transition() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_leave_accounting_transition_checkpoint
  AFTER UPDATE ON hr.employee_leave
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW WHEN (NEW.status IN ('approved','cancelled'))
  EXECUTE FUNCTION hr.check_employee_leave_accounting_transition();

CREATE FUNCTION hr.check_employee_leave_consumption_accounting()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.event_type='consumption' THEN
    IF NOT EXISTS (
      SELECT 1 FROM hr.employee_leave_balance_debit_link d
      WHERE (d.company_id,d.employee_id,d.leave_id,d.consumption_id)=
        (NEW.company_id,NEW.employee_id,NEW.leave_id,NEW.id)
    ) THEN
      RAISE EXCEPTION 'leave consumption requires its original balance debit'
        USING ERRCODE='P0409';
    END IF;
  ELSIF NOT EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_ledger b
    WHERE b.company_id=NEW.company_id AND b.consumption_reversal_id=NEW.id
      AND b.event_type='leave_reversal'
  ) THEN
    RAISE EXCEPTION 'leave consumption reversal requires its balance reversal'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.check_employee_leave_consumption_accounting() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_leave_consumption_accounting_checkpoint
  AFTER INSERT ON hr.employee_leave_consumption_ledger
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.check_employee_leave_consumption_accounting();

CREATE FUNCTION hr.check_employee_leave_balance_reversal()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  debit_amount numeric;
  expired_share numeric;
BEGIN
  IF EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_lot_allocation a
    WHERE a.company_id=NEW.company_id AND a.reduction_ledger_id=NEW.reverses_ledger_id
      AND NOT EXISTS (
        SELECT 1 FROM hr.employee_leave_balance_lot_allocation_reversal r
        WHERE r.company_id=a.company_id AND r.original_allocation_id=a.id
          AND r.reversal_ledger_id=NEW.id
      )
  ) THEN
    RAISE EXCEPTION 'leave balance reversal must account for each original allocation'
      USING ERRCODE='P0409';
  END IF;
  SELECT d.amount INTO STRICT debit_amount
  FROM hr.employee_leave_balance_ledger d
  WHERE (d.company_id,d.employee_id,d.leave_type,d.id)=
    (NEW.company_id,NEW.employee_id,NEW.leave_type,NEW.reverses_ledger_id);
  SELECT COALESCE(sum(r.amount-r.restored_amount),0) INTO expired_share
  FROM hr.employee_leave_balance_lot_allocation_reversal r
  WHERE r.company_id=NEW.company_id AND r.reversal_ledger_id=NEW.id;
  -- This restores live allocations and the original unallocated debt share.
  -- The expired share remains absent from the available balance.
  IF NEW.amount IS DISTINCT FROM -debit_amount-expired_share THEN
    RAISE EXCEPTION 'leave balance reversal does not match restorable amount'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.check_employee_leave_balance_reversal() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_leave_balance_reversal_checkpoint
  AFTER INSERT ON hr.employee_leave_balance_ledger
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW WHEN (NEW.event_type='leave_reversal')
  EXECUTE FUNCTION hr.check_employee_leave_balance_reversal();

CREATE FUNCTION hr.reject_employee_leave_history_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'leave request and accounting history is append only'
    USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.reject_employee_leave_history_mutation() FROM PUBLIC;
CREATE TRIGGER employee_leave_no_delete
  BEFORE DELETE ON hr.employee_leave
  FOR EACH ROW EXECUTE FUNCTION hr.reject_employee_leave_history_mutation();
CREATE TRIGGER employee_leave_history_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_leave_history
  FOR EACH ROW EXECUTE FUNCTION hr.reject_employee_leave_history_mutation();
CREATE TRIGGER employee_leave_balance_debit_link_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_leave_balance_debit_link
  FOR EACH ROW EXECUTE FUNCTION hr.reject_employee_leave_history_mutation();
CREATE TRIGGER employee_leave_balance_allocation_reversal_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_leave_balance_lot_allocation_reversal
  FOR EACH ROW EXECUTE FUNCTION hr.reject_employee_leave_history_mutation();

-- Keep migration 113's existing allocation contract. Only availability and
-- capacity use the dated net view. A new debit must still create its own
-- complete set of positive allocations.
CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_lot_allocation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  reduction_event text;
  reduction_amount numeric;
  reduction_unit text;
  reduction_effective_on date;
  reduction_version integer;
  reduction_operation uuid;
  reduction_required boolean;
  reduction_target_lot_id uuid;
  lot_unit text;
  lot_amount numeric;
  lot_effective_on date;
  lot_expires_on date;
  lot_source_event text;
  allocated_to_reduction numeric;
  allocated_at_reduction numeric;
  max_allocated_after_reduction numeric;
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
  SELECT event_type,amount,unit,effective_on,ledger_version,operation_id,
    allocation_required,allocation_target_lot_id
    INTO reduction_event,reduction_amount,reduction_unit,
      reduction_effective_on,reduction_version,reduction_operation,reduction_required,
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
  IF EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_ledger r
    WHERE r.company_id=NEW.company_id
      AND r.reverses_ledger_id=NEW.reduction_ledger_id
  ) THEN
    RAISE EXCEPTION 'cannot allocate an already reversed leave debit'
      USING ERRCODE='P0409';
  END IF;
  SELECT COALESCE(sum(a.amount),0) INTO allocated_to_reduction
  FROM hr.employee_leave_balance_lot_allocation a
  WHERE a.company_id=NEW.company_id AND a.reduction_ledger_id=NEW.reduction_ledger_id;
  IF allocated_to_reduction+NEW.amount>-reduction_amount THEN
    RAISE EXCEPTION 'leave allocations exceed their reduction' USING ERRCODE='P0409';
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
          FROM hr.employee_leave_balance_lot_allocation_net previous
          JOIN hr.employee_leave_balance_ledger previous_reduction
            ON previous_reduction.company_id=previous.company_id
              AND previous_reduction.id=previous.ledger_id
          WHERE previous.company_id=older.company_id
            AND previous.lot_id=older.id
            AND (previous_reduction.effective_on,previous_reduction.ledger_version)
              <=(reduction_effective_on,reduction_version)),0)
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
  -- A later restoration cannot make room at an earlier date. Check both
  -- the insertion point and every existing point affected by the reduction.
  SELECT COALESCE(sum(deltas.amount) FILTER (
      WHERE (deltas.effective_on,deltas.ledger_version)
        <=(reduction_effective_on,reduction_version)),0),
    COALESCE(max(deltas.running_amount) FILTER (
      WHERE (deltas.effective_on,deltas.ledger_version)
        >(reduction_effective_on,reduction_version)),0)
  INTO allocated_at_reduction,max_allocated_after_reduction
  FROM (
    SELECT a.amount,r.effective_on,r.ledger_version,
      sum(a.amount) OVER (ORDER BY r.effective_on,r.ledger_version
        ROWS UNBOUNDED PRECEDING) AS running_amount
    FROM hr.employee_leave_balance_lot_allocation_net a
    JOIN hr.employee_leave_balance_ledger r
      ON r.company_id=a.company_id AND r.id=a.ledger_id
    WHERE a.company_id=NEW.company_id AND a.lot_id=NEW.lot_id
  ) deltas;
  IF greatest(allocated_at_reduction,max_allocated_after_reduction)+NEW.amount>lot_amount THEN
    RAISE EXCEPTION 'leave balance lot is over-allocated' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_allocation_checkpoint()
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
              FROM hr.employee_leave_balance_lot_allocation_net a
              JOIN hr.employee_leave_balance_ledger r
                ON r.company_id=a.company_id AND r.id=a.ledger_id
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

-- Synchronize the initial row locks with the request flows. The 160 guard
-- will then acquire the payroll lock and validate the request/source. This is
-- a no-op lock acquisition for callers already inside their leave transaction.
CREATE FUNCTION hr.lock_employee_leave_consumption_request()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
      OR NOT hr.attendance_employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'leave consumption access denied' USING ERRCODE='42501';
  END IF;
  PERFORM 1 FROM hr.employee e
  WHERE (e.company_id,e.id)=(NEW.company_id,NEW.employee_id)
  FOR UPDATE;
  PERFORM 1 FROM hr.employee_leave l
  WHERE (l.company_id,l.employee_id,l.id)=(NEW.company_id,NEW.employee_id,NEW.leave_id)
  FOR UPDATE;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.lock_employee_leave_consumption_request() FROM PUBLIC;
CREATE TRIGGER a_employee_leave_consumption_request_lock
  BEFORE INSERT ON hr.employee_leave_consumption_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.lock_employee_leave_consumption_request();

REVOKE UPDATE,DELETE ON hr.employee_leave_history,
  hr.employee_leave_balance_debit_link,
  hr.employee_leave_balance_lot_allocation_reversal FROM PUBLIC;

DO $$
DECLARE api_role name;
BEGIN
  FOR api_role IN
    SELECT rolname FROM pg_roles WHERE rolname IN ('hrpro_api','hr_dev_api')
  LOOP
    EXECUTE format(
      'GRANT SELECT,INSERT ON hr.employee_leave_balance_debit_link,
        hr.employee_leave_balance_lot_allocation_reversal TO %I',api_role);
    EXECUTE format(
      'GRANT SELECT ON hr.employee_leave_balance_lot_allocation_net TO %I',api_role);
    EXECUTE format(
      'GRANT EXECUTE ON FUNCTION hr.leave_approval_is_non_consuming(uuid,uuid,uuid,integer)
        TO %I',api_role);
    EXECUTE format(
      'REVOKE UPDATE,DELETE ON hr.employee_leave_history,
        hr.employee_leave_balance_debit_link,
        hr.employee_leave_balance_lot_allocation_reversal FROM %I',api_role);
  END LOOP;
END
$$;
