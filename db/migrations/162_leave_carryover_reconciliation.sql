-- T052. Reconcile a cancelled leave only against an exact live accrual amount
-- when no bounded carryover reset can apply. Keep posted reset reductions and
-- all original history append-only.

ALTER TABLE hr.employee_leave_balance_lot_allocation_reversal
  DROP CONSTRAINT employee_leave_balance_lot_allocation_reversal_restored_amount_check,
  ADD CONSTRAINT employee_leave_balance_lot_allocation_reversal_restored_amount_check
    CHECK (restored_amount>=0 AND restored_amount<=amount
      AND restored_amount=trunc(restored_amount,6));

CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_reversal()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  debit hr.employee_leave_balance_ledger%ROWTYPE;
BEGIN
  IF NEW.event_type<>'leave_reversal' THEN RETURN NEW; END IF;

  -- Match the application ledger lock so reset, debit and reversal accounting
  -- for this company/employee/type cannot race across transactions.
  PERFORM pg_advisory_xact_lock(hashtextextended(
    NEW.company_id::text||':'||NEW.employee_id::text||':'||NEW.leave_type,0));

  SELECT d.* INTO debit
  FROM hr.employee_leave_balance_debit_link source
  JOIN hr.employee_leave_balance_ledger d
    ON (d.company_id,d.employee_id,d.leave_type,d.id)=
      (source.company_id,source.employee_id,source.leave_type,source.debit_ledger_id)
  JOIN hr.employee_leave_consumption_ledger r
    ON (r.company_id,r.employee_id,r.leave_id)=
      (source.company_id,source.employee_id,source.leave_id)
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

  -- A reset posted after the original debit (including a same-day reset with
  -- a greater ledger version) must already be a complete posted allocation.
  -- Its lot reductions also participate in the capacity calculation below.
  IF EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_ledger reset
    WHERE (reset.company_id,reset.employee_id,reset.leave_type)=
      (NEW.company_id,NEW.employee_id,NEW.leave_type)
      AND reset.event_type='carryover_expiry'
      AND reset.ledger_version>debit.ledger_version
      AND reset.effective_on<=NEW.effective_on
      AND (NOT reset.allocation_required OR COALESCE((
        SELECT sum(a.amount)
        FROM hr.employee_leave_balance_lot_allocation a
        WHERE a.company_id=reset.company_id
          AND a.reduction_ledger_id=reset.id
      ),0)<>-reset.amount)
  ) THEN
    RAISE EXCEPTION 'leave reversal has an unresolved posted carryover reset'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_reversal() FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_allocation_reversal()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  expected_restored numeric;
BEGIN
  IF NEW.allocated_by IS DISTINCT FROM hr.actor_id()
      OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
      OR NOT hr.attendance_employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'leave allocation reversal access denied' USING ERRCODE='42501';
  END IF;
  IF NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'leave allocation reversal operation does not match'
      USING ERRCODE='P0409';
  END IF;

  SELECT CASE
    WHEN source.event_type='accrual'
        AND l.expires_on IS NOT NULL AND l.expires_on<=r.effective_on
      THEN 0
    -- A posted reset after the debit, or any bounded/unknown carryover policy
    -- that could have applied between debit and reversal, consumes all
    -- restoration capacity for the original lots. Current net slack may come
    -- from later debits and cannot prove that the old debit survived the cap.
    WHEN source.event_type='accrual' AND (
      EXISTS (
        SELECT 1 FROM hr.employee_leave_balance_ledger reset
        WHERE (reset.company_id,reset.employee_id,reset.leave_type)=
          (debit.company_id,debit.employee_id,debit.leave_type)
          AND reset.event_type='carryover_expiry'
          AND reset.ledger_version>debit.ledger_version
          AND reset.effective_on<=r.effective_on
      )
      OR EXISTS (
        SELECT 1 FROM hr.company_leave_balance_policy p
        WHERE p.company_id=debit.company_id
          AND p.leave_type=debit.leave_type
          AND p.effective_from<=r.effective_on
          AND (p.effective_from>debit.effective_on OR p.id=(
            SELECT before_debit.id
            FROM hr.company_leave_balance_policy before_debit
            WHERE before_debit.company_id=debit.company_id
              AND before_debit.leave_type=debit.leave_type
              AND before_debit.effective_from<=debit.effective_on
            ORDER BY before_debit.effective_from DESC,before_debit.version DESC
            LIMIT 1
          ))
          AND (
            jsonb_typeof(p.configuration->'rules') IS DISTINCT FROM 'array'
            OR jsonb_array_length(CASE
              WHEN jsonb_typeof(p.configuration->'rules')='array'
                THEN p.configuration->'rules' ELSE '[]'::jsonb END)=0
            OR EXISTS (
              SELECT 1
              FROM jsonb_array_elements(CASE
                WHEN jsonb_typeof(p.configuration->'rules')='array'
                  THEN p.configuration->'rules' ELSE '[{}]'::jsonb END)
                AS rule_record(rule)
              WHERE COALESCE(rule_record.rule->'carryover'->>'mode','')<>'all'
            )
          )
      )
    ) THEN 0
    WHEN source.event_type='accrual'
        AND (l.expires_on IS NULL OR l.expires_on>r.effective_on)
      THEN least(a.amount,greatest(l.original_amount-COALESCE((
        SELECT sum(net.amount)
        FROM hr.employee_leave_balance_lot_allocation_net net
        JOIN hr.employee_leave_balance_ledger movement
          ON (movement.company_id,movement.employee_id,movement.leave_type,movement.id)=
             (net.company_id,net.employee_id,net.leave_type,net.ledger_id)
        WHERE (net.company_id,net.employee_id,net.leave_type,net.lot_id)=
          (a.company_id,a.employee_id,a.leave_type,a.lot_id)
          AND movement.effective_on<=r.effective_on
      ),0),0))
    ELSE NULL
  END
  INTO expected_restored
  FROM hr.employee_leave_balance_lot_allocation a
  JOIN hr.employee_leave_balance_lot l
    ON (l.company_id,l.employee_id,l.leave_type,l.id)=
      (a.company_id,a.employee_id,a.leave_type,a.lot_id)
  JOIN hr.employee_leave_balance_ledger source
    ON (source.company_id,source.employee_id,source.leave_type,source.id)=
      (l.company_id,l.employee_id,l.leave_type,l.source_ledger_id)
  JOIN hr.employee_leave_balance_ledger debit
    ON (debit.company_id,debit.employee_id,debit.leave_type,debit.id)=
      (a.company_id,a.employee_id,a.leave_type,a.reduction_ledger_id)
  JOIN hr.employee_leave_balance_ledger r
    ON (r.company_id,r.employee_id,r.leave_type)=
      (a.company_id,a.employee_id,a.leave_type)
    AND r.reverses_ledger_id=a.reduction_ledger_id
    AND r.id=NEW.reversal_ledger_id AND r.event_type='leave_reversal'
    AND r.created_by=NEW.allocated_by AND r.operation_id=NEW.operation_id
  WHERE (a.company_id,a.employee_id,a.leave_type,a.id,a.lot_id)=
    (NEW.company_id,NEW.employee_id,NEW.leave_type,NEW.original_allocation_id,NEW.lot_id)
    AND NEW.amount=a.amount;

  IF expected_restored IS NULL OR NEW.restored_amount IS DISTINCT FROM expected_restored THEN
    RAISE EXCEPTION 'leave allocation reversal does not match its provable live accrual amount'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_allocation_reversal() FROM PUBLIC;

-- The existing deferred checkpoint's equation remains unchanged. With lot
-- restorations forced to zero across possible caps, it permits only the
-- exact unallocated debt share and cannot use later debits to refill a lot.
