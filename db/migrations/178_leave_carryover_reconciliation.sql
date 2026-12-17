-- T052. Reconcile a cancelled leave only against an exact live accrual amount
-- when no bounded carryover reset can apply. Keep posted reset reductions and
-- all original history append-only.

-- The original constraint name exceeds PostgreSQL's 63-byte identifier limit
-- and is silently truncated when 161 creates it. Find its exact table/check
-- shape instead of relying on a name which differs by server truncation.
DO $migration$
DECLARE
  v_constraint name;
  v_count integer;
  v_restored_att smallint;
  v_amount_att smallint;
BEGIN
  SELECT attnum INTO v_restored_att
  FROM pg_attribute
  WHERE attrelid='hr.employee_leave_balance_lot_allocation_reversal'::regclass
    AND attname='restored_amount' AND NOT attisdropped;
  SELECT attnum INTO v_amount_att
  FROM pg_attribute
  WHERE attrelid='hr.employee_leave_balance_lot_allocation_reversal'::regclass
    AND attname='amount' AND NOT attisdropped;
  IF v_restored_att IS NULL OR v_amount_att IS NULL THEN
    RAISE EXCEPTION 'expected T051 restored_amount columns are missing'
      USING ERRCODE='P0409';
  END IF;

  SELECT count(*), (array_agg(conname))[1] INTO v_count, v_constraint
  FROM pg_constraint c
  WHERE c.conrelid='hr.employee_leave_balance_lot_allocation_reversal'::regclass
    AND c.contype='c'
    AND cardinality(c.conkey)=2
    AND c.conkey @> ARRAY[v_restored_att,v_amount_att]::smallint[]
    AND lower(pg_get_constraintdef(c.oid)) LIKE '%restored_amount%'
    AND lower(pg_get_constraintdef(c.oid)) LIKE '%any%'
    AND lower(pg_get_constraintdef(c.oid)) LIKE '%amount%'
    AND lower(pg_get_constraintdef(c.oid)) LIKE '%0%';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'expected exactly one T051 restored_amount IN (0,amount) check, found %',v_count
      USING ERRCODE='P0409';
  END IF;
  EXECUTE format(
    'ALTER TABLE hr.employee_leave_balance_lot_allocation_reversal DROP CONSTRAINT %I',
    v_constraint
  );
END
$migration$;

ALTER TABLE hr.employee_leave_balance_lot_allocation_reversal
  ADD CONSTRAINT employee_leave_balance_lot_reversal_restored_range_ck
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

-- Keep the exact T051 history/receipt proof, and recognize T050 approvals
-- created during the interval before T051 added the history decision marker.
-- The extra JSON flags alone are insufficient: no durable debit link or leave
-- consumption row may exist for this approval.
CREATE OR REPLACE FUNCTION hr.leave_approval_is_non_consuming(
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
            AND NOT (receipt.response ?| ARRAY['consumption_id','balance_ledger_version'])
            AND (
              receipt.response#>>'{consumption_preview,quantity}' ~ '^0(\.0+)?$'
              OR (
                jsonb_typeof(receipt.response->'consumes_balance')='boolean'
                AND receipt.response->>'consumes_balance'='false'
                AND jsonb_typeof(
                  receipt.response#>'{consumption_preview,consumes_balance}'
                )='boolean'
                AND receipt.response#>>'{consumption_preview,consumes_balance}'='false'
                AND NOT EXISTS (
                  SELECT 1 FROM hr.employee_leave_balance_debit_link debit
                  WHERE (debit.company_id,debit.employee_id,debit.leave_id)=
                    (h.company_id,h.employee_id,h.leave_id)
                )
                AND NOT EXISTS (
                  SELECT 1 FROM hr.employee_leave_consumption_ledger consumption
                  WHERE (consumption.company_id,consumption.employee_id,consumption.leave_id)=
                    (h.company_id,h.employee_id,h.leave_id)
                )
              )
            )
        )
      ))
  );
END
$$;
REVOKE ALL ON FUNCTION hr.leave_approval_is_non_consuming(uuid,uuid,uuid,integer)
  FROM PUBLIC;
