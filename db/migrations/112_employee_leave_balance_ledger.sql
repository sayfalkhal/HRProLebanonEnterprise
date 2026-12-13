CREATE TABLE hr.employee_leave_balance_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  leave_type text NOT NULL CHECK (leave_type IN
    ('annual','sick','unpaid','personal','other')),
  ledger_version integer NOT NULL CHECK (ledger_version > 0),
  event_type text NOT NULL CHECK (event_type IN (
    'opening_balance','adjustment','accrual','carryover_expiry','expiry','cap'
  )),
  amount numeric NOT NULL CHECK (amount <> 0 AND amount=trunc(amount,6)),
  unit text NOT NULL CHECK (unit IN ('days','hours')),
  effective_on date NOT NULL,
  period_start date,
  period_end date,
  policy_id uuid,
  policy_version integer,
  rule_id uuid,
  opening_request_id uuid,
  operation_id uuid NOT NULL,
  source_ciphertext bytea,
  reason_ciphertext bytea,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,employee_id,leave_type,ledger_version),
  UNIQUE(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,policy_id)
    REFERENCES hr.company_leave_balance_policy(company_id,id),
  CHECK ((period_start IS NULL)=(period_end IS NULL)),
  CHECK (period_end IS NULL OR period_end>=period_start),
  CHECK ((policy_id IS NULL)=(policy_version IS NULL)),
  CHECK (source_ciphertext IS NULL OR
    octet_length(source_ciphertext) BETWEEN 32 AND 16384),
  CHECK (reason_ciphertext IS NULL OR
    octet_length(reason_ciphertext) BETWEEN 32 AND 16384),
  CHECK ((event_type='opening_balance')=(opening_request_id IS NOT NULL)),
  CHECK (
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
  )
);

CREATE INDEX employee_leave_balance_ledger_as_of_idx
  ON hr.employee_leave_balance_ledger(
    company_id,employee_id,leave_type,effective_on,ledger_version);
CREATE UNIQUE INDEX employee_leave_balance_one_opening_idx
  ON hr.employee_leave_balance_ledger(company_id,employee_id,leave_type)
  WHERE event_type='opening_balance';
CREATE UNIQUE INDEX employee_leave_balance_accrual_period_idx
  ON hr.employee_leave_balance_ledger(
    company_id,employee_id,leave_type,period_start,period_end,rule_id)
  WHERE event_type='accrual';

ALTER TABLE hr.employee_leave_balance_ledger ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_leave_balance_ledger_read
  ON hr.employee_leave_balance_ledger FOR SELECT USING (
    hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage'))
  );
CREATE POLICY employee_leave_balance_ledger_append
  ON hr.employee_leave_balance_ledger FOR INSERT WITH CHECK (
    created_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
  );

CREATE FUNCTION hr.leave_balance_policies_for_employee(
  p_company_id uuid,p_employee_id uuid,p_leave_type text
)
RETURNS TABLE(
  id uuid,version integer,effective_from date,configuration jsonb,
  created_by uuid,created_at timestamptz
)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT hr.attendance_employee_has_access(
      p_company_id,p_employee_id,'employee.read_sensitive')
    OR NOT (hr.employee_has_access(p_company_id,p_employee_id,'employee.read')
      OR hr.employee_has_access(p_company_id,p_employee_id,'employee.manage')) THEN
    RAISE EXCEPTION 'leave balance access denied' USING ERRCODE='42501';
  END IF;
  RETURN QUERY
    SELECT p.id,p.version,p.effective_from,p.configuration,p.created_by,p.created_at
    FROM hr.company_leave_balance_policy p
    WHERE p.company_id=p_company_id AND p.leave_type=p_leave_type
    ORDER BY p.effective_from,p.version;
END
$$;
REVOKE ALL ON FUNCTION hr.leave_balance_policies_for_employee(uuid,uuid,text)
  FROM PUBLIC;

CREATE TABLE hr.employee_leave_balance_opening_request (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  leave_type text NOT NULL CHECK (leave_type IN
    ('annual','sick','unpaid','personal','other')),
  amount numeric NOT NULL CHECK (amount>0 AND amount=trunc(amount,6)),
  unit text NOT NULL CHECK (unit IN ('days','hours')),
  effective_on date NOT NULL,
  source_ciphertext bytea NOT NULL CHECK (
    octet_length(source_ciphertext) BETWEEN 32 AND 16384),
  reason_ciphertext bytea NOT NULL CHECK (
    octet_length(reason_ciphertext) BETWEEN 32 AND 16384),
  submitted_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_leave_balance_opening_request_idx
  ON hr.employee_leave_balance_opening_request(
    company_id,employee_id,leave_type,created_at DESC);
ALTER TABLE hr.employee_leave_balance_ledger
  ADD CONSTRAINT employee_leave_balance_opening_request_fk
  FOREIGN KEY(company_id,opening_request_id)
    REFERENCES hr.employee_leave_balance_opening_request(company_id,id);
CREATE UNIQUE INDEX employee_leave_balance_opening_request_ledger_idx
  ON hr.employee_leave_balance_ledger(company_id,opening_request_id)
  WHERE opening_request_id IS NOT NULL;
ALTER TABLE hr.employee_leave_balance_opening_request ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_leave_balance_opening_request_read
  ON hr.employee_leave_balance_opening_request FOR SELECT USING (
    hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage'))
  );
CREATE POLICY employee_leave_balance_opening_request_append
  ON hr.employee_leave_balance_opening_request FOR INSERT WITH CHECK (
    submitted_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
  );

CREATE TABLE hr.employee_leave_balance_opening_review (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  request_id uuid NOT NULL,
  decision text NOT NULL CHECK (decision IN ('approved','rejected')),
  ledger_version integer,
  reviewed_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  reviewed_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,request_id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.employee_leave_balance_opening_request(company_id,id),
  CHECK ((decision='approved')=(ledger_version IS NOT NULL))
);
ALTER TABLE hr.employee_leave_balance_opening_review ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_leave_balance_opening_review_read
  ON hr.employee_leave_balance_opening_review FOR SELECT USING (
    hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND (hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage'))
  );
CREATE POLICY employee_leave_balance_opening_review_append
  ON hr.employee_leave_balance_opening_review FOR INSERT WITH CHECK (
    reviewed_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive')
  );

CREATE FUNCTION hr.guard_employee_leave_balance_ledger()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  current_version integer;
  current_unit text;
  current_operation uuid;
  employee_archived timestamptz;
  policy_leave_type text;
  policy_effective_from date;
  policy_configuration jsonb;
  opening_request_amount numeric;
  opening_request_unit text;
  opening_request_effective_on date;
  opening_request_source bytea;
  opening_request_reason bytea;
  opening_request_employee uuid;
  opening_request_leave_type text;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'leave balance actor mismatch' USING ERRCODE='42501';
  END IF;
  current_operation := NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF current_operation IS NULL OR NEW.operation_id IS DISTINCT FROM current_operation THEN
    RAISE EXCEPTION 'leave balance operation mismatch' USING ERRCODE='P0409';
  END IF;
  IF NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
    OR NOT hr.attendance_employee_has_access(
      NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'leave balance access denied' USING ERRCODE='42501';
  END IF;

  SELECT archived_at INTO employee_archived FROM hr.employee
  WHERE company_id=NEW.company_id AND id=NEW.employee_id FOR UPDATE;
  IF NOT FOUND OR employee_archived IS NOT NULL THEN
    RAISE EXCEPTION 'leave balance employee unavailable' USING ERRCODE='P0409';
  END IF;

  SELECT COALESCE(MAX(ledger_version),0),
      (array_agg(unit ORDER BY ledger_version DESC))[1]
    INTO current_version,current_unit
  FROM hr.employee_leave_balance_ledger
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
    AND leave_type=NEW.leave_type;
  IF NEW.ledger_version<>current_version+1 THEN
    RAISE EXCEPTION 'leave balance version conflict' USING ERRCODE='P0409';
  END IF;
  IF current_unit IS NOT NULL AND current_unit<>NEW.unit THEN
    RAISE EXCEPTION 'leave balance unit conflict' USING ERRCODE='P0409';
  END IF;
  IF NEW.event_type='opening_balance' AND current_version<>0 THEN
    RAISE EXCEPTION 'leave balance opening already exists' USING ERRCODE='P0409';
  END IF;
  IF NEW.event_type='opening_balance' THEN
    SELECT amount,unit,effective_on,source_ciphertext,reason_ciphertext,
      employee_id,leave_type
      INTO opening_request_amount,opening_request_unit,opening_request_effective_on,
        opening_request_source,opening_request_reason,opening_request_employee,
        opening_request_leave_type
    FROM hr.employee_leave_balance_opening_request
    WHERE company_id=NEW.company_id AND id=NEW.opening_request_id
      AND submitted_by<>NEW.created_by
      AND NOT EXISTS (
        SELECT 1 FROM hr.employee_leave_balance_opening_review r
        WHERE r.company_id=NEW.company_id AND r.request_id=NEW.opening_request_id
      )
    FOR UPDATE;
    IF NOT FOUND OR opening_request_employee<>NEW.employee_id
      OR opening_request_leave_type<>NEW.leave_type
      OR opening_request_amount<>NEW.amount
      OR opening_request_unit<>NEW.unit
      OR opening_request_effective_on<>NEW.effective_on
      OR opening_request_source IS DISTINCT FROM NEW.source_ciphertext
      OR opening_request_reason IS DISTINCT FROM NEW.reason_ciphertext THEN
      RAISE EXCEPTION 'leave balance opening request mismatch' USING ERRCODE='P0409';
    END IF;
  END IF;

  IF NEW.policy_id IS NOT NULL THEN
    SELECT leave_type,effective_from,configuration
      INTO policy_leave_type,policy_effective_from,policy_configuration
    FROM hr.company_leave_balance_policy
    WHERE company_id=NEW.company_id AND id=NEW.policy_id
      AND version=NEW.policy_version;
    IF NOT FOUND OR policy_leave_type<>NEW.leave_type
      OR policy_effective_from>NEW.effective_on THEN
      RAISE EXCEPTION 'leave balance policy unavailable' USING ERRCODE='P0409';
    END IF;
    IF NEW.event_type='accrual' AND NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(
        CASE WHEN jsonb_typeof(policy_configuration->'rules')='array'
          THEN policy_configuration->'rules' ELSE '[]'::jsonb END) rule
      WHERE rule->>'rule_id'=NEW.rule_id::text
    ) THEN
      RAISE EXCEPTION 'leave balance policy rule unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_ledger() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_ledger_guard
  BEFORE INSERT ON hr.employee_leave_balance_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_balance_ledger();

CREATE FUNCTION hr.guard_employee_leave_balance_opening_request()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  employee_archived timestamptz;
BEGIN
  IF NEW.submitted_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'leave balance opening submitter mismatch' USING ERRCODE='42501';
  END IF;
  IF NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
    OR NOT hr.attendance_employee_has_access(
      NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'leave balance opening access denied' USING ERRCODE='42501';
  END IF;
  SELECT archived_at INTO employee_archived FROM hr.employee
  WHERE company_id=NEW.company_id AND id=NEW.employee_id FOR UPDATE;
  IF NOT FOUND OR employee_archived IS NOT NULL THEN
    RAISE EXCEPTION 'leave balance opening employee unavailable' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_opening_request() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_opening_request_guard
  BEFORE INSERT ON hr.employee_leave_balance_opening_request
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_balance_opening_request();

CREATE FUNCTION hr.guard_employee_leave_balance_opening_review()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  submitter uuid;
  current_operation uuid;
BEGIN
  IF NEW.reviewed_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'leave balance reviewer mismatch' USING ERRCODE='42501';
  END IF;
  current_operation := NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF current_operation IS NULL OR NEW.operation_id IS DISTINCT FROM current_operation THEN
    RAISE EXCEPTION 'leave balance review operation mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT submitted_by INTO submitter
  FROM hr.employee_leave_balance_opening_request
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
    AND id=NEW.request_id FOR UPDATE;
  IF NOT FOUND OR submitter=NEW.reviewed_by THEN
    RAISE EXCEPTION 'leave balance opening review conflict' USING ERRCODE='P0409';
  END IF;
  IF NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.manage')
    OR NOT hr.employee_has_access(
      NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'leave balance review access denied' USING ERRCODE='42501';
  END IF;
  IF NEW.decision='approved' AND NOT EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_ledger l
    WHERE l.company_id=NEW.company_id AND l.employee_id=NEW.employee_id
      AND l.leave_type=(SELECT r.leave_type
        FROM hr.employee_leave_balance_opening_request r
        WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id)
      AND l.event_type='opening_balance' AND l.ledger_version=NEW.ledger_version
      AND l.opening_request_id=NEW.request_id
  ) THEN
    RAISE EXCEPTION 'leave balance opening ledger event missing' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_opening_review() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_opening_review_guard
  BEFORE INSERT ON hr.employee_leave_balance_opening_review
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_balance_opening_review();

CREATE FUNCTION hr.guard_employee_leave_balance_opening_ledger_review()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.event_type='opening_balance' AND NOT EXISTS (
    SELECT 1 FROM hr.employee_leave_balance_opening_review r
    WHERE r.company_id=NEW.company_id AND r.request_id=NEW.opening_request_id
      AND r.employee_id=NEW.employee_id AND r.decision='approved'
      AND r.reviewed_by=NEW.created_by AND r.ledger_version=NEW.ledger_version
  ) THEN
    RAISE EXCEPTION 'leave balance opening approval missing' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_leave_balance_opening_ledger_review()
  FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_leave_balance_opening_ledger_review_guard
  AFTER INSERT ON hr.employee_leave_balance_ledger
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_leave_balance_opening_ledger_review();

CREATE FUNCTION hr.prevent_employee_leave_balance_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'leave balance histories are append only' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.prevent_employee_leave_balance_mutation() FROM PUBLIC;
CREATE TRIGGER employee_leave_balance_ledger_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_leave_balance_ledger
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_employee_leave_balance_mutation();
CREATE TRIGGER employee_leave_balance_opening_request_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_leave_balance_opening_request
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_employee_leave_balance_mutation();
CREATE TRIGGER employee_leave_balance_opening_review_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_leave_balance_opening_review
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_employee_leave_balance_mutation();

REVOKE UPDATE,DELETE ON hr.employee_leave_balance_ledger,
  hr.employee_leave_balance_opening_request,
  hr.employee_leave_balance_opening_review FROM PUBLIC;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_balance_ledger TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_balance_opening_request TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_balance_opening_review TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.leave_balance_policies_for_employee(uuid,uuid,text) TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_leave_balance_ledger, hr.employee_leave_balance_opening_request, hr.employee_leave_balance_opening_review FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_balance_ledger TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_balance_opening_request TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_leave_balance_opening_review TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.leave_balance_policies_for_employee(uuid,uuid,text) TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_leave_balance_ledger, hr.employee_leave_balance_opening_request, hr.employee_leave_balance_opening_review FROM hr_dev_api';
  END IF;
END
$$;
