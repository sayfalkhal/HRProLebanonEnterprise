-- T056: independent compensatory leave accounting in exact integer minutes.
-- This migration is additive. Historical overtime decisions retain an unknown
-- settlement method (NULL); they are never inferred or credited by backfill.

ALTER TABLE hr.attendance_overtime_decision
  ADD COLUMN settlement_method text,
  ADD CONSTRAINT attendance_overtime_decision_settlement_method_ck
    CHECK (settlement_method IS NULL OR
      (decision='approved' AND settlement_method IN ('cash','compensatory_leave'))),
  ADD CONSTRAINT attendance_overtime_decision_company_id_request_id_key
    UNIQUE(company_id,id,request_id);

CREATE FUNCTION hr.require_overtime_decision_settlement_method()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.decision='approved' AND NEW.settlement_method IS NULL THEN
    RAISE EXCEPTION 'new approved overtime decisions require an explicit settlement method'
      USING ERRCODE='P0409';
  ELSIF NEW.decision<>'approved' AND NEW.settlement_method IS NOT NULL THEN
    RAISE EXCEPTION 'only approved overtime decisions may store a settlement method'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.require_overtime_decision_settlement_method() FROM PUBLIC;
CREATE TRIGGER attendance_overtime_decision_settlement_method_guard
  BEFORE INSERT ON hr.attendance_overtime_decision
  FOR EACH ROW EXECUTE FUNCTION hr.require_overtime_decision_settlement_method();

ALTER TABLE hr.attendance_overtime_request
  ADD CONSTRAINT attendance_overtime_request_company_id_id_employee_key
    UNIQUE(company_id,id,employee_id);

ALTER TABLE hr.employee_leave
  DROP CONSTRAINT employee_leave_leave_type_check,
  ADD CONSTRAINT employee_leave_leave_type_check
    CHECK (leave_type IN ('annual','sick','unpaid','personal','other','compensatory'));

-- Explicit policy history. NULL expiry_days means the company explicitly chose
-- no expiry; no default statutory or contractual period is assumed.
CREATE TABLE hr.company_compensatory_leave_policy (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  version integer NOT NULL CHECK(version>0),
  effective_from date NOT NULL,
  expiry_mode text NOT NULL CHECK(expiry_mode IN ('none','after_days')),
  expiry_days integer,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,version),
  UNIQUE(company_id,effective_from),
  CHECK ((expiry_mode='none' AND expiry_days IS NULL)
    OR (expiry_mode='after_days' AND expiry_days IS NOT NULL
      AND expiry_days BETWEEN 1 AND 36500))
);
ALTER TABLE hr.company_compensatory_leave_policy ENABLE ROW LEVEL SECURITY;
CREATE POLICY company_compensatory_leave_policy_read
  ON hr.company_compensatory_leave_policy FOR SELECT USING (
    hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY company_compensatory_leave_policy_append
  ON hr.company_compensatory_leave_policy FOR INSERT WITH CHECK (
    created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.employee_compensatory_leave_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  event_type text NOT NULL CHECK(event_type IN
    ('credit','consumption','reversal','consumption_reversal','expiry')),
  minutes_delta integer NOT NULL CHECK(minutes_delta<>0),
  decision_id uuid,
  request_id uuid,
  credit_entry_id uuid,
  leave_id uuid,
  reverses_entry_id uuid,
  policy_version integer,
  effective_on date NOT NULL,
  expires_on date,
  idempotency_key text NOT NULL CHECK(length(idempotency_key) BETWEEN 1 AND 300),
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  operation_id uuid NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id,employee_id),
  UNIQUE(company_id,idempotency_key),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,decision_id,request_id)
    REFERENCES hr.attendance_overtime_decision(company_id,id,request_id),
  FOREIGN KEY(company_id,request_id,employee_id)
    REFERENCES hr.attendance_overtime_request(company_id,id,employee_id),
  FOREIGN KEY(company_id,employee_id,leave_id)
    REFERENCES hr.employee_leave(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id,credit_entry_id)
    REFERENCES hr.employee_compensatory_leave_ledger(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id,reverses_entry_id)
    REFERENCES hr.employee_compensatory_leave_ledger(company_id,employee_id,id),
  FOREIGN KEY(company_id,policy_version)
    REFERENCES hr.company_compensatory_leave_policy(company_id,version),
  CHECK (expires_on IS NULL OR expires_on>effective_on),
  CHECK (
    (event_type='credit' AND minutes_delta>0 AND decision_id IS NOT NULL
      AND request_id IS NOT NULL AND credit_entry_id IS NULL
      AND leave_id IS NULL AND reverses_entry_id IS NULL
      AND policy_version IS NOT NULL)
    OR (event_type='consumption' AND minutes_delta<0
      AND decision_id IS NULL AND request_id IS NULL
      AND credit_entry_id IS NOT NULL AND leave_id IS NOT NULL
      AND reverses_entry_id IS NULL AND policy_version IS NULL
      AND expires_on IS NULL)
    OR (event_type='reversal' AND minutes_delta<0
      AND decision_id IS NULL AND request_id IS NULL
      AND credit_entry_id IS NOT NULL AND leave_id IS NULL
      AND reverses_entry_id IS NOT NULL AND policy_version IS NULL
      AND expires_on IS NULL)
    OR (event_type='consumption_reversal' AND minutes_delta>0
      AND decision_id IS NULL AND request_id IS NULL
      AND credit_entry_id IS NOT NULL AND leave_id IS NOT NULL
      AND reverses_entry_id IS NOT NULL AND policy_version IS NULL
      AND expires_on IS NULL)
    OR (event_type='expiry' AND minutes_delta<0
      AND decision_id IS NULL AND request_id IS NULL
      AND credit_entry_id IS NOT NULL AND leave_id IS NULL
      AND reverses_entry_id IS NULL AND policy_version IS NULL
      AND expires_on IS NULL)
  )
);

CREATE UNIQUE INDEX employee_compensatory_leave_one_credit_per_decision_idx
  ON hr.employee_compensatory_leave_ledger(company_id,decision_id)
  WHERE event_type='credit';
CREATE UNIQUE INDEX employee_compensatory_leave_one_grant_reversal_idx
  ON hr.employee_compensatory_leave_ledger(company_id,reverses_entry_id)
  WHERE event_type='reversal';
CREATE UNIQUE INDEX employee_compensatory_leave_one_credit_expiry_idx
  ON hr.employee_compensatory_leave_ledger(company_id,credit_entry_id)
  WHERE event_type='expiry';
CREATE UNIQUE INDEX employee_compensatory_leave_consumption_leg_idx
  ON hr.employee_compensatory_leave_ledger(company_id,leave_id,credit_entry_id)
  WHERE event_type='consumption';
CREATE INDEX employee_compensatory_leave_ledger_employee_idx
  ON hr.employee_compensatory_leave_ledger(
    company_id,employee_id,effective_on,id);
CREATE INDEX employee_compensatory_leave_ledger_credit_idx
  ON hr.employee_compensatory_leave_ledger(
    company_id,credit_entry_id,effective_on,id)
  WHERE credit_entry_id IS NOT NULL;

ALTER TABLE hr.employee_compensatory_leave_ledger ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_compensatory_leave_ledger_read
  ON hr.employee_compensatory_leave_ledger FOR SELECT USING (
    hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage'))
  );
CREATE POLICY employee_compensatory_leave_ledger_append
  ON hr.employee_compensatory_leave_ledger FOR INSERT WITH CHECK (
    created_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive')
  );

CREATE FUNCTION hr.guard_compensatory_leave_policy_append_only()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'compensatory leave policy history is append-only'
    USING ERRCODE='P0409';
END
$$;
CREATE TRIGGER company_compensatory_leave_policy_immutable
  BEFORE UPDATE OR DELETE ON hr.company_compensatory_leave_policy
  FOR EACH ROW EXECUTE FUNCTION hr.guard_compensatory_leave_policy_append_only();

-- The immutable source decision remains available for audit. Cancellation is
-- an additional record, never a mutation of the approved decision.
CREATE TABLE hr.attendance_overtime_decision_cancellation (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  decision_id uuid NOT NULL,
  request_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  operation_id uuid NOT NULL,
  idempotency_key text NOT NULL CHECK(length(idempotency_key) BETWEEN 1 AND 300),
  cancelled_by uuid NOT NULL REFERENCES hr.app_user(id),
  effective_on date NOT NULL,
  reason_ciphertext bytea NOT NULL CHECK(
    octet_length(reason_ciphertext) BETWEEN 32 AND 16384),
  cancelled_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,decision_id),
  UNIQUE(company_id,idempotency_key),
  FOREIGN KEY(company_id,decision_id,request_id)
    REFERENCES hr.attendance_overtime_decision(company_id,id,request_id),
  FOREIGN KEY(company_id,request_id,employee_id)
    REFERENCES hr.attendance_overtime_request(company_id,id,employee_id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);
ALTER TABLE hr.attendance_overtime_decision_cancellation ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_overtime_decision_cancellation_read
  ON hr.attendance_overtime_decision_cancellation FOR SELECT USING (
    hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage')));
CREATE POLICY attendance_overtime_decision_cancellation_append
  ON hr.attendance_overtime_decision_cancellation FOR INSERT WITH CHECK (
    cancelled_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive'));

CREATE FUNCTION hr.guard_attendance_overtime_decision_cancellation()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
DECLARE
  v_archived timestamptz;
  v_employee uuid;
  v_operation uuid;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'overtime decision cancellation history is append-only'
      USING ERRCODE='P0409';
  END IF;
  v_operation := NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF NEW.cancelled_by IS DISTINCT FROM hr.actor_id()
      OR v_operation IS NULL OR NEW.operation_id IS DISTINCT FROM v_operation THEN
    RAISE EXCEPTION 'overtime cancellation actor or operation mismatch'
      USING ERRCODE='42501';
  END IF;
  IF NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
      OR NOT hr.attendance_employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'overtime cancellation access denied' USING ERRCODE='42501';
  END IF;
  SELECT archived_at INTO v_archived FROM hr.employee
  WHERE company_id=NEW.company_id AND id=NEW.employee_id FOR UPDATE;
  IF NOT FOUND OR v_archived IS NOT NULL THEN
    RAISE EXCEPTION 'overtime cancellation employee unavailable'
      USING ERRCODE='P0409';
  END IF;
  SELECT r.employee_id INTO v_employee
  FROM hr.attendance_overtime_decision d
  JOIN hr.attendance_overtime_request r
    ON (r.company_id,r.id)=(d.company_id,d.request_id)
  WHERE (d.company_id,d.id,d.request_id)=
    (NEW.company_id,NEW.decision_id,NEW.request_id)
    AND d.decision='approved';
  IF NOT FOUND OR v_employee IS DISTINCT FROM NEW.employee_id THEN
    RAISE EXCEPTION 'overtime cancellation source decision mismatch'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER attendance_overtime_decision_cancellation_guard
  BEFORE INSERT OR UPDATE OR DELETE
  ON hr.attendance_overtime_decision_cancellation
  FOR EACH ROW EXECUTE FUNCTION hr.guard_attendance_overtime_decision_cancellation();

CREATE FUNCTION hr.guard_employee_compensatory_leave_ledger()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
DECLARE
  v_actor uuid;
  v_operation uuid;
  v_archived timestamptz;
  v_request_employee uuid;
  v_approved_minutes integer;
  v_decision_settlement text;
  v_policy hr.company_compensatory_leave_policy%ROWTYPE;
  v_credit hr.employee_compensatory_leave_ledger%ROWTYPE;
  v_original hr.employee_compensatory_leave_ledger%ROWTYPE;
  v_old_payload jsonb;
  v_remaining integer;
  v_reversible integer;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'compensatory leave ledger is append-only'
      USING ERRCODE='P0409';
  END IF;

  v_actor := hr.actor_id();
  v_operation := NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF NEW.created_by IS DISTINCT FROM v_actor OR v_operation IS NULL
      OR NEW.operation_id IS DISTINCT FROM v_operation THEN
    RAISE EXCEPTION 'compensatory leave actor or operation mismatch'
      USING ERRCODE='42501';
  END IF;
  IF NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
      OR NOT hr.attendance_employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'compensatory leave access denied' USING ERRCODE='42501';
  END IF;

  -- One employee row lock serializes credit, consumption, reversal and expiry
  -- for that tenant-scoped balance without relying on a read-then-write race.
  SELECT archived_at INTO v_archived FROM hr.employee
  WHERE company_id=NEW.company_id AND id=NEW.employee_id FOR UPDATE;
  IF NOT FOUND OR v_archived IS NOT NULL THEN
    RAISE EXCEPTION 'compensatory leave employee unavailable'
      USING ERRCODE='P0409';
  END IF;

  NEW.payload := jsonb_build_object(
    'company_id',NEW.company_id,'employee_id',NEW.employee_id,
    'event_type',NEW.event_type,'minutes_delta',NEW.minutes_delta,
    'decision_id',NEW.decision_id,'request_id',NEW.request_id,
    'credit_entry_id',NEW.credit_entry_id,'leave_id',NEW.leave_id,
    'reverses_entry_id',NEW.reverses_entry_id,
    'policy_version',NEW.policy_version,'effective_on',NEW.effective_on,
    'expires_on',NEW.expires_on);

  SELECT payload INTO v_old_payload FROM hr.employee_compensatory_leave_ledger
  WHERE company_id=NEW.company_id AND idempotency_key=NEW.idempotency_key;
  IF FOUND THEN
    IF v_old_payload IS DISTINCT FROM NEW.payload THEN
      RAISE EXCEPTION 'compensatory leave idempotency key payload conflict'
        USING ERRCODE='P0409';
    END IF;
    -- Same-key retries do not append another accounting movement. The caller
    -- reloads the existing row to return its canonical identifier.
    RETURN NULL;
  END IF;

  IF NEW.event_type='credit' THEN
    SELECT r.employee_id,d.approved_minutes,d.settlement_method
      INTO v_request_employee,v_approved_minutes,v_decision_settlement
    FROM hr.attendance_overtime_decision d
    JOIN hr.attendance_overtime_request r
      ON (r.company_id,r.id)=(d.company_id,d.request_id)
    WHERE (d.company_id,d.id,d.request_id)=
      (NEW.company_id,NEW.decision_id,NEW.request_id)
      AND d.decision='approved';
    IF NOT FOUND OR v_request_employee IS DISTINCT FROM NEW.employee_id
        OR v_decision_settlement IS DISTINCT FROM 'compensatory_leave'
        OR v_approved_minutes IS DISTINCT FROM NEW.minutes_delta THEN
      RAISE EXCEPTION 'compensatory leave credit does not match approved overtime decision'
        USING ERRCODE='P0409';
    END IF;
    IF EXISTS (
      SELECT 1 FROM hr.attendance_overtime_decision_cancellation x
      WHERE (x.company_id,x.decision_id)=(NEW.company_id,NEW.decision_id)
    ) THEN
      RAISE EXCEPTION 'cancelled overtime decisions cannot grant compensatory leave'
        USING ERRCODE='P0409';
    END IF;

    SELECT * INTO v_policy FROM hr.company_compensatory_leave_policy p
    WHERE p.company_id=NEW.company_id AND p.effective_from<=NEW.effective_on
    ORDER BY p.effective_from DESC,p.version DESC LIMIT 1;
    IF NOT FOUND OR v_policy.version IS DISTINCT FROM NEW.policy_version THEN
      RAISE EXCEPTION 'explicit compensatory leave expiry policy is required'
        USING ERRCODE='P0409';
    END IF;
    IF (v_policy.expiry_mode='none' AND NEW.expires_on IS NOT NULL)
      OR (v_policy.expiry_mode='after_days' AND
        NEW.expires_on IS DISTINCT FROM NEW.effective_on+v_policy.expiry_days) THEN
      RAISE EXCEPTION 'compensatory leave expiry does not match explicit company policy'
        USING ERRCODE='P0409';
    END IF;
    IF NEW.idempotency_key IS DISTINCT FROM
      ('compensatory-leave:v1:'||NEW.company_id::text||':'||NEW.decision_id::text) THEN
      RAISE EXCEPTION 'compensatory leave credit key must bind company and decision'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    SELECT * INTO v_credit FROM hr.employee_compensatory_leave_ledger c
    WHERE (c.company_id,c.employee_id,c.id)=
      (NEW.company_id,NEW.employee_id,NEW.credit_entry_id)
      AND c.event_type='credit' FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'compensatory leave source credit unavailable'
        USING ERRCODE='P0409';
    END IF;
    IF v_credit.expires_on IS NOT NULL AND NEW.effective_on>v_credit.expires_on
      AND NEW.event_type NOT IN ('expiry','consumption_reversal') THEN
      RAISE EXCEPTION 'compensatory leave source credit expired'
        USING ERRCODE='P0409';
    END IF;
    IF EXISTS (
      SELECT 1 FROM hr.employee_compensatory_leave_ledger later
      WHERE later.company_id=NEW.company_id
        AND later.credit_entry_id=v_credit.id
        AND later.effective_on>NEW.effective_on
    ) THEN
      RAISE EXCEPTION 'compensatory leave events must be posted in effective-date order'
        USING ERRCODE='P0409';
    END IF;

    IF NEW.event_type='consumption' THEN
      IF NOT EXISTS (
        SELECT 1 FROM hr.employee_leave l
        WHERE (l.company_id,l.employee_id,l.id,l.leave_type)=
          (NEW.company_id,NEW.employee_id,NEW.leave_id,'compensatory')
          AND l.status IN ('pending','approved')
      ) THEN
        RAISE EXCEPTION 'compensatory leave consumption must link the matching leave request'
          USING ERRCODE='P0409';
      END IF;
      SELECT v_credit.minutes_delta + COALESCE(sum(m.minutes_delta),0)
        INTO v_remaining
      FROM hr.employee_compensatory_leave_ledger m
      WHERE m.company_id=NEW.company_id AND m.credit_entry_id=v_credit.id
        AND m.effective_on<=NEW.effective_on;
      IF v_remaining+NEW.minutes_delta<0 THEN
        RAISE EXCEPTION 'compensatory leave balance cannot become negative'
          USING ERRCODE='P0409';
      END IF;
    ELSIF NEW.event_type='reversal' THEN
      IF NEW.reverses_entry_id IS DISTINCT FROM v_credit.id OR EXISTS (
        SELECT 1 FROM hr.employee_compensatory_leave_ledger c
        WHERE c.company_id=NEW.company_id AND c.credit_entry_id=v_credit.id
          AND c.event_type='consumption'
      ) OR NOT EXISTS (
        SELECT 1 FROM hr.attendance_overtime_decision_cancellation x
        WHERE (x.company_id,x.decision_id,x.request_id,x.employee_id)=
          (v_credit.company_id,v_credit.decision_id,v_credit.request_id,v_credit.employee_id)
      ) THEN
        RAISE EXCEPTION 'a consumed compensatory credit cannot be cancelled'
          USING ERRCODE='P0409';
      END IF;
      SELECT v_credit.minutes_delta+COALESCE(sum(m.minutes_delta),0)
        INTO v_remaining FROM hr.employee_compensatory_leave_ledger m
      WHERE m.company_id=NEW.company_id AND m.credit_entry_id=v_credit.id
        AND m.effective_on<=NEW.effective_on;
      IF NEW.minutes_delta<>-v_remaining THEN
        RAISE EXCEPTION 'compensatory leave cancellation must reverse exactly the remaining credit'
          USING ERRCODE='P0409';
      END IF;
    ELSIF NEW.event_type='consumption_reversal' THEN
      SELECT * INTO v_original FROM hr.employee_compensatory_leave_ledger o
      WHERE (o.company_id,o.employee_id,o.id,o.event_type,o.credit_entry_id,o.leave_id)=
        (NEW.company_id,NEW.employee_id,NEW.reverses_entry_id,
          'consumption',NEW.credit_entry_id,NEW.leave_id);
      IF NOT FOUND THEN
        RAISE EXCEPTION 'compensatory leave consumption reversal source mismatch'
          USING ERRCODE='P0409';
      END IF;
      SELECT abs(v_original.minutes_delta)-COALESCE(sum(r.minutes_delta),0)
        INTO v_reversible FROM hr.employee_compensatory_leave_ledger r
      WHERE r.company_id=NEW.company_id
        AND r.event_type='consumption_reversal'
        AND r.reverses_entry_id=v_original.id
        AND r.effective_on<=NEW.effective_on;
      IF NEW.minutes_delta>v_reversible THEN
        RAISE EXCEPTION 'compensatory leave usage reversal exceeds consumed amount'
          USING ERRCODE='P0409';
      END IF;
    ELSIF NEW.event_type='expiry' THEN
      IF v_credit.expires_on IS NULL OR NEW.effective_on<=v_credit.expires_on THEN
        RAISE EXCEPTION 'compensatory leave credit is not expired'
          USING ERRCODE='P0409';
      END IF;
      SELECT v_credit.minutes_delta+COALESCE(sum(m.minutes_delta),0)
        INTO v_remaining FROM hr.employee_compensatory_leave_ledger m
      WHERE m.company_id=NEW.company_id AND m.credit_entry_id=v_credit.id
        AND m.effective_on<=NEW.effective_on;
      IF NEW.minutes_delta<>-v_remaining THEN
        RAISE EXCEPTION 'compensatory leave expiry must close the remaining source credit'
          USING ERRCODE='P0409';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER employee_compensatory_leave_ledger_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_compensatory_leave_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_compensatory_leave_ledger();

CREATE VIEW hr.employee_compensatory_leave_balance
  WITH (security_invoker=true) AS
SELECT l.company_id,l.employee_id,
  COALESCE(sum(l.minutes_delta) FILTER (
    WHERE (l.event_type='credit' AND (l.expires_on IS NULL OR l.expires_on>CURRENT_DATE))
      OR (l.event_type NOT IN ('credit','expiry') AND EXISTS (
        SELECT 1 FROM hr.employee_compensatory_leave_ledger c
        WHERE c.company_id=l.company_id AND c.id=l.credit_entry_id
          AND (c.expires_on IS NULL OR c.expires_on>CURRENT_DATE)
      ))),0)::bigint AS balance_minutes
FROM hr.employee_compensatory_leave_ledger l
WHERE l.effective_on<=CURRENT_DATE
GROUP BY l.company_id,l.employee_id;

-- Existing T052 approval/cancellation accounting remains the default. The
-- compensatory path must be backed only by its minute ledger and never mixed
-- with day/hour ledger records.
CREATE OR REPLACE FUNCTION hr.check_employee_leave_accounting_transition()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  source_id uuid;
  consumption_marked boolean;
  history_operation uuid;
  history_date date;
  history_actor uuid;
BEGIN
  IF NEW.leave_type='compensatory' THEN
    SELECT c.id INTO source_id
    FROM hr.employee_compensatory_leave_ledger c
    WHERE (c.company_id,c.employee_id,c.leave_id)=
      (NEW.company_id,NEW.employee_id,NEW.id)
      AND c.event_type='consumption';
    IF NEW.status='approved' THEN
      SELECT h.approval_balance_consumption INTO consumption_marked
      FROM hr.employee_leave_history h
      WHERE (h.company_id,h.employee_id,h.leave_id,h.version)=
        (NEW.company_id,NEW.employee_id,NEW.id,NEW.version)
        AND h.previous_status='pending' AND h.new_status='approved';
      IF consumption_marked IS DISTINCT FROM (source_id IS NOT NULL) THEN
        RAISE EXCEPTION 'compensatory leave approval requires minute-ledger accounting status'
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
        RAISE EXCEPTION 'compensatory leave cancellation has no matching status history'
          USING ERRCODE='P0409';
      END IF;
      IF source_id IS NULL OR EXISTS (
        SELECT 1
        FROM hr.employee_compensatory_leave_ledger c
        WHERE (c.company_id,c.employee_id,c.leave_id,c.event_type)=
            (NEW.company_id,NEW.employee_id,NEW.id,'consumption')
          AND COALESCE((
            SELECT sum(r.minutes_delta)
            FROM hr.employee_compensatory_leave_ledger r
            WHERE (r.company_id,r.employee_id,r.leave_id,r.reverses_entry_id,
              r.event_type,r.operation_id,r.effective_on,r.created_by)=
              (c.company_id,c.employee_id,c.leave_id,c.id,
                'consumption_reversal',history_operation,history_date,history_actor)
          ),0)<>abs(c.minutes_delta)
      ) THEN
        RAISE EXCEPTION 'compensatory cancellation requires append-only minute reversal'
          USING ERRCODE='P0409';
      END IF;
    END IF;
    RETURN NULL;
  END IF;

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


REVOKE ALL ON TABLE hr.company_compensatory_leave_policy,
  hr.employee_compensatory_leave_ledger,
  hr.attendance_overtime_decision_cancellation,
  hr.employee_compensatory_leave_balance FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.require_overtime_decision_settlement_method(),
  hr.guard_compensatory_leave_policy_append_only(),
  hr.guard_attendance_overtime_decision_cancellation(),
  hr.guard_employee_compensatory_leave_ledger(),
  hr.check_employee_leave_accounting_transition() FROM PUBLIC;
