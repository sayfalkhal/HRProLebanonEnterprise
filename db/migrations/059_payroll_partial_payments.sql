ALTER TABLE hr.payroll_run_payment
  ADD COLUMN voucher_no integer;

WITH operation_dates AS (
  SELECT company_id,run_id,operation_id,min(recorded_at) AS recorded_at
  FROM hr.payroll_run_payment
  GROUP BY company_id,run_id,operation_id
), numbered AS (
  SELECT company_id,run_id,operation_id,
    dense_rank() OVER (
      PARTITION BY company_id,run_id ORDER BY recorded_at,operation_id
    )::integer AS voucher_no
  FROM operation_dates
)
UPDATE hr.payroll_run_payment p SET voucher_no=n.voucher_no
FROM numbered n
WHERE p.company_id=n.company_id AND p.run_id=n.run_id
  AND p.operation_id=n.operation_id;

ALTER TABLE hr.payroll_run_payment
  ALTER COLUMN voucher_no SET NOT NULL,
  ADD CONSTRAINT payroll_run_payment_voucher_no_check CHECK (voucher_no>0);

ALTER TABLE hr.payroll_run_payment
  DROP CONSTRAINT payroll_run_payment_company_id_run_id_currency_key;

ALTER TABLE hr.payroll_run_payment
  ADD CONSTRAINT payroll_run_payment_voucher_currency_key
    UNIQUE(company_id,run_id,voucher_no,currency);

CREATE OR REPLACE FUNCTION hr.validate_payroll_run_payment()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  run_status text;
  expected_minor numeric;
  settled_minor numeric;
BEGIN
  IF NEW.recorded_by IS DISTINCT FROM hr.actor_id()
     OR NEW.operation_id IS DISTINCT FROM
       nullif(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'payroll payment requires the authenticated operation'
      USING ERRCODE='P0409';
  END IF;
  SELECT status INTO run_status FROM hr.payroll_run
  WHERE company_id=NEW.company_id AND id=NEW.run_id FOR UPDATE;
  IF run_status IS DISTINCT FROM 'locked'
     OR EXISTS (
       SELECT 1 FROM hr.payroll_run_correction c
       WHERE c.company_id=NEW.company_id AND c.run_id=NEW.run_id
         AND c.status IN ('pending','approved')) THEN
    RAISE EXCEPTION 'only an uncorrected locked payroll run can be paid'
      USING ERRCODE='P0409';
  END IF;
  SELECT COALESCE(sum(CASE WHEN l.kind='earning' THEN l.amount_minor
    ELSE -l.amount_minor END),0)::numeric INTO expected_minor
  FROM hr.payroll_run_line l
  WHERE l.company_id=NEW.company_id AND l.run_id=NEW.run_id
    AND l.currency=NEW.currency;
  SELECT COALESCE(sum(p.amount_minor),0)::numeric INTO settled_minor
  FROM hr.payroll_run_payment p
  WHERE p.company_id=NEW.company_id AND p.run_id=NEW.run_id
    AND p.currency=NEW.currency;
  IF expected_minor<=0 OR NEW.amount_minor>expected_minor-settled_minor THEN
    RAISE EXCEPTION 'payment exceeds the outstanding currency balance'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE INDEX payroll_run_payment_voucher_idx
  ON hr.payroll_run_payment(company_id,run_id,voucher_no,currency);
