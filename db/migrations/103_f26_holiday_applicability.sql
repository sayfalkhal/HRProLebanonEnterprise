-- F26: effective-dated applicability decisions scoped to one branch or one
-- employee, plus immutable attendance-period close snapshots.

CREATE TABLE hr.attendance_holiday_applicability_rule (
  id uuid NOT NULL,
  company_id uuid NOT NULL REFERENCES hr.company(id),
  holiday_id uuid NOT NULL,
  branch_id uuid,
  employee_id uuid,
  effective_from date NOT NULL,
  applicability text NOT NULL
    CHECK (applicability IN ('applicable','not_applicable')),
  reason_ciphertext bytea NOT NULL
    CHECK (octet_length(reason_ciphertext) BETWEEN 30 AND 4096),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,holiday_id)
    REFERENCES hr.attendance_company_holiday(company_id,id),
  FOREIGN KEY(company_id,branch_id)
    REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  CHECK ((branch_id IS NOT NULL) <> (employee_id IS NOT NULL))
);

CREATE UNIQUE INDEX attendance_holiday_rule_branch_effective_uq
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,branch_id,effective_from)
  WHERE branch_id IS NOT NULL;
CREATE UNIQUE INDEX attendance_holiday_rule_employee_effective_uq
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,employee_id,effective_from)
  WHERE employee_id IS NOT NULL;
CREATE INDEX attendance_holiday_rule_effective_lookup_idx
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,effective_from DESC);

ALTER TABLE hr.attendance_holiday_applicability_rule ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_holiday_rule_read
  ON hr.attendance_holiday_applicability_rule FOR SELECT
  USING (
    (branch_id IS NOT NULL AND hr.attendance_branch_access(
      company_id,branch_id,'employee.read_sensitive'))
    OR (employee_id IS NOT NULL AND hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive'))
  );
CREATE POLICY attendance_holiday_rule_insert
  ON hr.attendance_holiday_applicability_rule FOR INSERT
  WITH CHECK (
    created_by=hr.actor_id()
    AND EXISTS (
      SELECT 1 FROM hr.attendance_company_holiday h
      WHERE h.company_id=attendance_holiday_applicability_rule.company_id
        AND h.id=attendance_holiday_applicability_rule.holiday_id
        AND h.archived_at IS NULL
        AND h.holiday_on>=attendance_holiday_applicability_rule.effective_from
        AND (h.holiday_scope='company' OR EXISTS (
          SELECT 1 FROM hr.attendance_holiday_applicability_review r
          WHERE r.company_id=h.company_id AND r.holiday_id=h.id))
    )
    AND hr.attendance_period_is_open(
      attendance_holiday_applicability_rule.company_id,
      CASE WHEN attendance_holiday_applicability_rule.branch_id IS NOT NULL
        THEN ARRAY[attendance_holiday_applicability_rule.branch_id]
        ELSE (SELECT CASE WHEN e.branch_id IS NULL THEN NULL::uuid[]
          ELSE ARRAY[e.branch_id] END
          FROM hr.employee e
          WHERE e.company_id=attendance_holiday_applicability_rule.company_id
            AND e.id=attendance_holiday_applicability_rule.employee_id)
      END,
      (SELECT h.holiday_on::timestamp AT TIME ZONE 'Asia/Beirut'
        FROM hr.attendance_company_holiday h
        WHERE h.company_id=attendance_holiday_applicability_rule.company_id
          AND h.id=attendance_holiday_applicability_rule.holiday_id)
    )
    AND (
      (branch_id IS NOT NULL
        AND hr.attendance_branch_write_access(
          company_id,branch_id,'employee.manage')
        AND hr.attendance_branch_access(
          company_id,branch_id,'employee.read_sensitive'))
      OR (employee_id IS NOT NULL
        AND hr.attendance_employee_write_access(
          company_id,employee_id,'employee.manage')
        AND hr.attendance_employee_has_access(
          company_id,employee_id,'employee.read_sensitive')
        AND EXISTS (
          SELECT 1 FROM hr.employee e
          WHERE e.company_id=attendance_holiday_applicability_rule.company_id
            AND e.id=attendance_holiday_applicability_rule.employee_id
            AND e.archived_at IS NULL
        ))
    )
  );

-- A close event must be addressable together with its period for the immutable
-- snapshot FK below. The existing (company_id,id) primary key remains intact.
ALTER TABLE hr.attendance_period_event
  ADD CONSTRAINT attendance_period_event_company_period_id_uq
  UNIQUE(company_id,period_id,id),
  ADD COLUMN f26_holiday_snapshot_version smallint
    CHECK (f26_holiday_snapshot_version IS NULL OR f26_holiday_snapshot_version=1);

CREATE TABLE hr.attendance_period_holiday_snapshot_set (
  company_id uuid NOT NULL,
  period_id uuid NOT NULL,
  close_event_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  branch_id_at_close uuid,
  expected_row_count integer NOT NULL CHECK (expected_row_count>=0),
  expected_holiday_ids uuid[] NOT NULL DEFAULT '{}'::uuid[],
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,close_event_id,employee_id),
  FOREIGN KEY(company_id,period_id,close_event_id)
    REFERENCES hr.attendance_period_event(company_id,period_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,branch_id_at_close)
    REFERENCES hr.branch(company_id,id),
  CHECK (cardinality(expected_holiday_ids)<=1000)
);

CREATE FUNCTION hr.attendance_period_holiday_snapshot_set_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE close_actor uuid; close_event text; snapshot_version smallint;
  employee_branch uuid; period_start date; period_end date;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'holiday snapshot set actor mismatch' USING ERRCODE='42501';
  END IF;
  SELECT ev.actor_id,ev.event,ev.f26_holiday_snapshot_version,
    p.starts_on,p.ends_on,e.branch_id
    INTO close_actor,close_event,snapshot_version,period_start,period_end,
      employee_branch
  FROM hr.attendance_period_event ev
  JOIN hr.attendance_period p
    ON p.company_id=ev.company_id AND p.id=ev.period_id
  JOIN hr.employee e ON e.company_id=p.company_id AND e.id=NEW.employee_id
  WHERE ev.company_id=NEW.company_id AND ev.period_id=NEW.period_id
    AND ev.id=NEW.close_event_id;
  IF NOT FOUND OR close_event <> 'closed'
      OR snapshot_version IS DISTINCT FROM 1
      OR close_actor <> NEW.created_by THEN
    RAISE EXCEPTION 'holiday snapshot set close event mismatch' USING ERRCODE='P0409';
  END IF;
  IF employee_branch IS DISTINCT FROM NEW.branch_id_at_close THEN
    RAISE EXCEPTION 'holiday snapshot set branch mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.expected_row_count <> cardinality(NEW.expected_holiday_ids) THEN
    RAISE EXCEPTION 'holiday snapshot set row count mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.expected_holiday_ids IS DISTINCT FROM ARRAY(
    SELECT DISTINCT holiday_id
    FROM unnest(NEW.expected_holiday_ids) AS ids(holiday_id)
    ORDER BY holiday_id
  ) THEN
    RAISE EXCEPTION 'holiday snapshot set IDs must be sorted and unique'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.expected_holiday_ids IS DISTINCT FROM ARRAY(
    SELECT h.id
    FROM hr.attendance_company_holiday h
    WHERE h.company_id=NEW.company_id
      AND h.holiday_on BETWEEN period_start AND period_end
      AND (h.archived_at IS NULL OR h.holiday_on <=
        (h.archived_at AT TIME ZONE 'Asia/Beirut')::date)
    ORDER BY h.id
  ) THEN
    RAISE EXCEPTION 'holiday snapshot set does not match period calendar'
      USING ERRCODE='P0409';
  END IF;
  IF cardinality(NEW.expected_holiday_ids) <> (
    SELECT count(*) FROM unnest(NEW.expected_holiday_ids) AS ids(holiday_id)
      JOIN hr.attendance_company_holiday h
        ON h.company_id=NEW.company_id AND h.id=ids.holiday_id
      WHERE h.holiday_on BETWEEN period_start AND period_end
  ) THEN
    RAISE EXCEPTION 'holiday snapshot set contains an out-of-period holiday'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_period_holiday_snapshot_set_guard() FROM PUBLIC;
CREATE TRIGGER attendance_period_holiday_snapshot_set_guard_trg
  BEFORE INSERT ON hr.attendance_period_holiday_snapshot_set
  FOR EACH ROW EXECUTE FUNCTION hr.attendance_period_holiday_snapshot_set_guard();

CREATE TABLE hr.attendance_period_holiday_snapshot (
  company_id uuid NOT NULL,
  period_id uuid NOT NULL,
  close_event_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  holiday_id uuid NOT NULL,
  holiday_on date NOT NULL,
  branch_id_at_close uuid,
  base_applicability text NOT NULL
    CHECK (base_applicability IN ('applicable','not_applicable','review_required')),
  applicability text NOT NULL
    CHECK (applicability IN ('applicable','not_applicable','review_required')),
  work_required boolean NOT NULL,
  applicability_source text NOT NULL
    CHECK (applicability_source IN ('company','branch','employee')),
  rule_id uuid,
  rule_effective_from date,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,close_event_id,employee_id,holiday_id),
  FOREIGN KEY(company_id,close_event_id,employee_id)
    REFERENCES hr.attendance_period_holiday_snapshot_set(
      company_id,close_event_id,employee_id),
  FOREIGN KEY(company_id,period_id)
    REFERENCES hr.attendance_period(company_id,id),
  FOREIGN KEY(company_id,period_id,close_event_id)
    REFERENCES hr.attendance_period_event(company_id,period_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,holiday_id)
    REFERENCES hr.attendance_company_holiday(company_id,id),
  FOREIGN KEY(company_id,rule_id)
    REFERENCES hr.attendance_holiday_applicability_rule(company_id,id),
  FOREIGN KEY(company_id,branch_id_at_close)
    REFERENCES hr.branch(company_id,id),
  CHECK ((rule_id IS NULL) = (rule_effective_from IS NULL)),
  CHECK ((applicability_source='company') = (rule_id IS NULL)),
  CHECK (applicability_source<>'branch' OR branch_id_at_close IS NOT NULL),
  CHECK (base_applicability<>'review_required' OR
    (applicability='review_required' AND applicability_source='company'
      AND rule_id IS NULL)),
  CHECK (rule_effective_from IS NULL OR rule_effective_from <= holiday_on)
);
CREATE INDEX attendance_period_holiday_snapshot_employee_idx
  ON hr.attendance_period_holiday_snapshot(
    company_id,employee_id,holiday_on,close_event_id);

CREATE FUNCTION hr.attendance_period_holiday_snapshot_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE close_actor uuid; close_event text; snapshot_version smallint;
  period_start date; period_end date; set_branch uuid;
  expected_holiday_ids uuid[];
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'holiday snapshot actor mismatch' USING ERRCODE='42501';
  END IF;
  SELECT ev.actor_id,ev.event,ev.f26_holiday_snapshot_version,
    p.starts_on,p.ends_on,ss.branch_id_at_close,ss.expected_holiday_ids
    INTO close_actor,close_event,snapshot_version,period_start,period_end,
      set_branch,expected_holiday_ids
  FROM hr.attendance_period_event ev
  JOIN hr.attendance_period p
    ON p.company_id=ev.company_id AND p.id=ev.period_id
  JOIN hr.attendance_period_holiday_snapshot_set ss
    ON ss.company_id=ev.company_id AND ss.period_id=ev.period_id
      AND ss.close_event_id=ev.id AND ss.employee_id=NEW.employee_id
  WHERE ev.company_id=NEW.company_id AND ev.period_id=NEW.period_id
    AND ev.id=NEW.close_event_id;
  IF NOT FOUND OR close_event <> 'closed'
      OR snapshot_version IS DISTINCT FROM 1
      OR close_actor <> NEW.created_by THEN
    RAISE EXCEPTION 'holiday snapshot close event mismatch' USING ERRCODE='P0409';
  END IF;
  IF set_branch IS DISTINCT FROM NEW.branch_id_at_close THEN
    RAISE EXCEPTION 'holiday snapshot set branch mismatch' USING ERRCODE='P0409';
  END IF;
  IF NOT NEW.holiday_id=ANY(expected_holiday_ids) THEN
    RAISE EXCEPTION 'holiday snapshot is outside its expected set' USING ERRCODE='P0409';
  END IF;
  IF NEW.holiday_on < period_start OR NEW.holiday_on > period_end THEN
    RAISE EXCEPTION 'holiday snapshot date outside period' USING ERRCODE='P0409';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM hr.employee e
    WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
      AND e.branch_id IS NOT DISTINCT FROM NEW.branch_id_at_close
  ) THEN
    RAISE EXCEPTION 'holiday snapshot employee scope mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.rule_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.id=NEW.rule_id
      AND r.holiday_id=NEW.holiday_id
      AND r.effective_from=NEW.rule_effective_from
      AND r.applicability=NEW.applicability
      AND ((NEW.applicability_source='employee'
          AND r.employee_id=NEW.employee_id AND r.branch_id IS NULL)
        OR (NEW.applicability_source='branch'
          AND r.branch_id=NEW.branch_id_at_close AND r.employee_id IS NULL))
  ) THEN
    RAISE EXCEPTION 'holiday snapshot rule scope mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_period_holiday_snapshot_guard() FROM PUBLIC;
CREATE TRIGGER attendance_period_holiday_snapshot_guard_trg
  BEFORE INSERT ON hr.attendance_period_holiday_snapshot
  FOR EACH ROW EXECUTE FUNCTION hr.attendance_period_holiday_snapshot_guard();

ALTER TABLE hr.attendance_period_holiday_snapshot ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_period_holiday_snapshot_read
  ON hr.attendance_period_holiday_snapshot FOR SELECT
  USING (hr.attendance_employee_has_access(
    company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY attendance_period_holiday_snapshot_insert
  ON hr.attendance_period_holiday_snapshot FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

ALTER TABLE hr.attendance_period_holiday_snapshot_set ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_period_holiday_snapshot_set_read
  ON hr.attendance_period_holiday_snapshot_set FOR SELECT
  USING (hr.attendance_employee_has_access(
    company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY attendance_period_holiday_snapshot_set_insert
  ON hr.attendance_period_holiday_snapshot_set FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE FUNCTION hr.attendance_holiday_branch_rule_may_apply(
  p_company_id uuid,p_employee_id uuid,p_holiday_id uuid,p_holiday_on date
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_company_id IS NOT NULL AND p_employee_id IS NOT NULL
    AND p_holiday_id IS NOT NULL AND p_holiday_on IS NOT NULL
    AND hr.attendance_employee_has_access(
      p_company_id,p_employee_id,'employee.read_sensitive')
    AND EXISTS (
      SELECT 1 FROM hr.attendance_holiday_applicability_rule r
      JOIN hr.attendance_company_holiday h
        ON h.company_id=r.company_id AND h.id=r.holiday_id
      WHERE r.company_id=p_company_id AND r.holiday_id=p_holiday_id
        AND r.branch_id IS NOT NULL AND r.effective_from<=p_holiday_on
        AND h.holiday_on=p_holiday_on
    )
$$;
REVOKE ALL ON FUNCTION hr.attendance_holiday_branch_rule_may_apply(
  uuid,uuid,uuid,date) FROM PUBLIC;
