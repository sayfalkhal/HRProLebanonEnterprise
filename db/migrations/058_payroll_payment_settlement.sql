CREATE TABLE hr.payroll_run_payment (
  company_id uuid NOT NULL,
  id uuid NOT NULL,
  run_id uuid NOT NULL,
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  amount_minor bigint NOT NULL CHECK (amount_minor > 0),
  method text NOT NULL CHECK (method IN ('cash','bank_transfer','cheque','other')),
  paid_on date NOT NULL,
  reference_ciphertext bytea NOT NULL CHECK (octet_length(reference_ciphertext)>=32),
  recorded_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,run_id,currency),
  UNIQUE(company_id,run_id,operation_id,currency),
  FOREIGN KEY(company_id,run_id) REFERENCES hr.payroll_run(company_id,id)
);

CREATE INDEX payroll_run_payment_history_idx
  ON hr.payroll_run_payment(company_id,run_id,paid_on,id);

ALTER TABLE hr.payroll_run_payment ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_run_payment_read ON hr.payroll_run_payment
  FOR SELECT USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY payroll_run_payment_insert ON hr.payroll_run_payment
  FOR INSERT WITH CHECK (recorded_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE FUNCTION hr.validate_payroll_run_payment()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  run_status text;
  expected_minor numeric;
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
  IF expected_minor<=0 OR expected_minor<>NEW.amount_minor THEN
    RAISE EXCEPTION 'payment must exactly match the payroll currency total'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER payroll_run_payment_validate
  BEFORE INSERT ON hr.payroll_run_payment
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_run_payment();

CREATE FUNCTION hr.validate_payroll_paid_settlement()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.to_status<>'paid' THEN RETURN NEW; END IF;
  IF NEW.from_status<>'locked' THEN
    RAISE EXCEPTION 'payment must follow a locked payroll run'
      USING ERRCODE='P0409';
  END IF;
  IF EXISTS (
    SELECT 1 FROM hr.payroll_run_correction c
    WHERE c.company_id=NEW.company_id AND c.run_id=NEW.run_id
      AND c.status IN ('pending','approved')) THEN
    RAISE EXCEPTION 'payroll with an active correction cannot be paid'
      USING ERRCODE='P0409';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM hr.payroll_run_line l
    WHERE l.company_id=NEW.company_id AND l.run_id=NEW.run_id) THEN
    RAISE EXCEPTION 'payroll with no lines cannot be paid'
      USING ERRCODE='P0409';
  END IF;
  IF EXISTS (
    WITH expected AS (
      SELECT currency,sum(CASE WHEN kind='earning' THEN amount_minor
        ELSE -amount_minor END)::numeric AS amount_minor
      FROM hr.payroll_run_line
      WHERE company_id=NEW.company_id AND run_id=NEW.run_id
      GROUP BY currency
    ), recorded AS (
      SELECT currency,sum(amount_minor)::numeric AS amount_minor
      FROM hr.payroll_run_payment
      WHERE company_id=NEW.company_id AND run_id=NEW.run_id
      GROUP BY currency
    )
    SELECT 1 FROM expected e FULL JOIN recorded r USING(currency)
    WHERE e.amount_minor IS DISTINCT FROM r.amount_minor
       OR e.amount_minor<=0
  ) THEN
    RAISE EXCEPTION 'all currency totals must be settled exactly before payment'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE TRIGGER payroll_run_paid_settlement_validate
  BEFORE INSERT ON hr.payroll_run_transition
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_paid_settlement();
