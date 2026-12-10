-- F26 contract-scoped applicability consumes the immutable F28 contract
-- eligibility event history. Resolve eligibility by effective_on as of the
-- holiday date; do not consult mutable contract status or recorded_at.

ALTER TABLE hr.attendance_holiday_applicability_rule
  ADD COLUMN contract_id uuid,
  ADD CONSTRAINT attendance_holiday_rule_contract_owner_check
    CHECK (contract_id IS NULL OR employee_id IS NOT NULL),
  ADD CONSTRAINT attendance_holiday_rule_contract_fk
    FOREIGN KEY(company_id,employee_id,contract_id)
    REFERENCES hr.employee_contract(company_id,employee_id,id);

-- Direct employee rules and contract-specific rules are separate selectors.
-- Let each contract have its own rule on a date without weakening uniqueness
-- for the existing direct employee selector.
DROP INDEX attendance_holiday_rule_employee_effective_uq;
CREATE UNIQUE INDEX attendance_holiday_rule_employee_effective_uq
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,employee_id,effective_from)
  WHERE employee_id IS NOT NULL AND contract_id IS NULL;

CREATE UNIQUE INDEX attendance_holiday_rule_contract_effective_uq
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,employee_id,contract_id,effective_from)
  WHERE contract_id IS NOT NULL;
CREATE INDEX attendance_holiday_rule_contract_lookup_idx
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,employee_id,contract_id,effective_from DESC)
  WHERE contract_id IS NOT NULL;

CREATE FUNCTION hr.guard_attendance_holiday_contract_rule()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE holiday_on date; contract_start date; contract_end date;
  latest_eligibility text;
BEGIN
  IF NEW.contract_id IS NULL THEN RETURN NEW; END IF;
  SELECT h.holiday_on,c.starts_on,c.ends_on
    INTO holiday_on,contract_start,contract_end
  FROM hr.attendance_company_holiday h
  JOIN hr.employee_contract c ON c.company_id=h.company_id
    AND c.employee_id=NEW.employee_id AND c.id=NEW.contract_id
  WHERE h.company_id=NEW.company_id AND h.id=NEW.holiday_id
  FOR SHARE OF h,c;
  IF NOT FOUND OR holiday_on<contract_start
      OR (contract_end IS NOT NULL AND holiday_on>contract_end) THEN
    RAISE EXCEPTION 'holiday contract target is outside inclusive contract interval'
      USING ERRCODE='P0409';
  END IF;
  SELECT ev.eligibility INTO latest_eligibility
  FROM hr.employee_contract_eligibility_event ev
  WHERE ev.company_id=NEW.company_id AND ev.employee_id=NEW.employee_id
    AND ev.contract_id=NEW.contract_id AND ev.effective_on<=holiday_on
  ORDER BY ev.effective_on DESC,ev.event_version DESC LIMIT 1;
  IF NOT FOUND OR latest_eligibility IS DISTINCT FROM 'eligible' THEN
    RAISE EXCEPTION 'holiday contract target lacks effective eligibility'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_attendance_holiday_contract_rule() FROM PUBLIC;
CREATE TRIGGER attendance_holiday_contract_rule_guard
  BEFORE INSERT ON hr.attendance_holiday_applicability_rule
  FOR EACH ROW EXECUTE FUNCTION hr.guard_attendance_holiday_contract_rule();

-- employee_id is the contract owner key for a contract target. It remains
-- the single selector target, while contract_id narrows that target to one
-- exact contract. Existing employee rules have contract_id IS NULL.
DROP POLICY attendance_holiday_rule_read
  ON hr.attendance_holiday_applicability_rule;
CREATE POLICY attendance_holiday_rule_read
  ON hr.attendance_holiday_applicability_rule FOR SELECT USING (
    (branch_id IS NOT NULL AND hr.attendance_branch_access(
      company_id,branch_id,'employee.read_sensitive'))
    OR (employee_id IS NOT NULL AND hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive'))
    OR ((employment_type_id IS NOT NULL OR employee_group_id IS NOT NULL)
      AND hr.can_access(company_id,'employee.read_sensitive')));

DROP POLICY attendance_holiday_rule_insert
  ON hr.attendance_holiday_applicability_rule;
CREATE POLICY attendance_holiday_rule_insert
  ON hr.attendance_holiday_applicability_rule FOR INSERT WITH CHECK (
    created_by=hr.actor_id()
    AND EXISTS (SELECT 1 FROM hr.attendance_company_holiday h
      WHERE h.company_id=attendance_holiday_applicability_rule.company_id
        AND h.id=attendance_holiday_applicability_rule.holiday_id
        AND h.archived_at IS NULL
        AND h.holiday_on>=attendance_holiday_applicability_rule.effective_from
        AND (h.holiday_scope='company' OR EXISTS (
          SELECT 1 FROM hr.attendance_holiday_applicability_review r
          WHERE r.company_id=h.company_id AND r.holiday_id=h.id)))
    AND hr.attendance_period_is_open(
      attendance_holiday_applicability_rule.company_id,
      CASE WHEN branch_id IS NOT NULL THEN ARRAY[branch_id]
        WHEN employee_id IS NOT NULL THEN (SELECT CASE WHEN e.branch_id IS NULL
          THEN NULL::uuid[] ELSE ARRAY[e.branch_id] END FROM hr.employee e
          WHERE e.company_id=attendance_holiday_applicability_rule.company_id
            AND e.id=attendance_holiday_applicability_rule.employee_id)
        ELSE NULL::uuid[] END,
      (SELECT h.holiday_on::timestamp AT TIME ZONE 'Asia/Beirut'
        FROM hr.attendance_company_holiday h
        WHERE h.company_id=attendance_holiday_applicability_rule.company_id
          AND h.id=attendance_holiday_applicability_rule.holiday_id))
    AND ((branch_id IS NOT NULL AND hr.attendance_branch_write_access(
          attendance_holiday_applicability_rule.company_id,branch_id,'employee.manage')
        AND hr.attendance_branch_access(
          attendance_holiday_applicability_rule.company_id,branch_id,'employee.read_sensitive'))
      OR (employee_id IS NOT NULL AND contract_id IS NULL
        AND hr.attendance_employee_write_access(
          attendance_holiday_applicability_rule.company_id,employee_id,'employee.manage')
        AND hr.attendance_employee_has_access(
          attendance_holiday_applicability_rule.company_id,employee_id,'employee.read_sensitive')
        AND EXISTS (SELECT 1 FROM hr.employee e
          WHERE e.company_id=attendance_holiday_applicability_rule.company_id
            AND e.id=attendance_holiday_applicability_rule.employee_id
            AND e.archived_at IS NULL))
      OR ((employment_type_id IS NOT NULL OR employee_group_id IS NOT NULL)
        AND hr.can_access(attendance_holiday_applicability_rule.company_id,'employee.manage')
        AND hr.can_access(attendance_holiday_applicability_rule.company_id,'employee.read_sensitive')
        AND (employment_type_id IS NULL OR EXISTS (SELECT 1
          FROM hr.employment_type t
          WHERE t.company_id=attendance_holiday_applicability_rule.company_id
            AND t.id=attendance_holiday_applicability_rule.employment_type_id
            AND t.archived_at IS NULL))
        AND (employee_group_id IS NULL OR EXISTS (SELECT 1
          FROM hr.employee_group g
          WHERE g.company_id=attendance_holiday_applicability_rule.company_id
            AND g.id=attendance_holiday_applicability_rule.employee_group_id
            AND g.archived_at IS NULL)))
      OR (contract_id IS NOT NULL
        AND hr.attendance_employee_write_access(
          attendance_holiday_applicability_rule.company_id,employee_id,'employee.manage')
        AND hr.attendance_employee_has_access(
          attendance_holiday_applicability_rule.company_id,employee_id,'employee.read_sensitive')
        AND EXISTS (SELECT 1 FROM hr.employee e
          WHERE e.company_id=attendance_holiday_applicability_rule.company_id
            AND e.id=attendance_holiday_applicability_rule.employee_id
            AND e.archived_at IS NULL)
        AND EXISTS (
        SELECT 1 FROM hr.employee_contract c
        JOIN hr.attendance_company_holiday h
          ON h.company_id=c.company_id
         AND h.id=attendance_holiday_applicability_rule.holiday_id
        JOIN LATERAL (
          SELECT ev.eligibility FROM hr.employee_contract_eligibility_event ev
          WHERE ev.company_id=c.company_id AND ev.employee_id=c.employee_id
            AND ev.contract_id=c.id AND ev.effective_on<=h.holiday_on
          ORDER BY ev.effective_on DESC,ev.event_version DESC LIMIT 1
        ) latest ON latest.eligibility='eligible'
        WHERE c.company_id=attendance_holiday_applicability_rule.company_id
          AND c.employee_id=attendance_holiday_applicability_rule.employee_id
          AND c.id=attendance_holiday_applicability_rule.contract_id
          AND c.starts_on<=h.holiday_on
          AND (c.ends_on IS NULL OR c.ends_on>=h.holiday_on))))
  );

ALTER TABLE hr.attendance_period_holiday_snapshot
  DROP CONSTRAINT attendance_period_holiday_snapshot_applicability_source_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_applicability_source_check
    CHECK (applicability_source IN
      ('company','branch','employee','employment_type','employee_group',
       'combined','contract')),
  DROP CONSTRAINT attendance_period_holiday_snapshot_source_count_shape_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_count_shape_check
    CHECK (expected_rule_source_count IS NULL OR
      (applicability_source='company' AND expected_rule_source_count=0) OR
      (applicability_source='combined' AND expected_rule_source_count>=2) OR
      (applicability_source='employee_group' AND expected_rule_source_count>=1) OR
      (applicability_source IN ('branch','employee','employment_type')
        AND expected_rule_source_count=1) OR
      (applicability_source='contract' AND expected_rule_source_count>=1));

ALTER TABLE hr.attendance_period_holiday_snapshot
  DROP CONSTRAINT attendance_period_holiday_snapshot_scalar_rule_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_scalar_rule_check
    CHECK ((applicability_source IN ('company','combined','employee_group')
        OR (applicability_source='contract' AND expected_rule_source_count>1))
      = (rule_id IS NULL));

ALTER TABLE hr.attendance_period_holiday_snapshot_rule_source
  DROP CONSTRAINT attendance_period_holiday_snapshot_rule_source_source_kind_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_rule_source_source_kind_check
    CHECK (source_kind IN
      ('branch','employee','employment_type','employee_group','contract')),
  ADD COLUMN contract_id uuid,
  ADD COLUMN contract_event_id bigint,
  ADD COLUMN contract_event_version integer,
  ADD COLUMN contract_event_effective_on date,
  ADD COLUMN contract_eligibility text,
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_contract_fk
    FOREIGN KEY(company_id,employee_id,contract_id)
    REFERENCES hr.employee_contract(company_id,employee_id,id),
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_contract_event_fk
    FOREIGN KEY(company_id,employee_id,contract_id,contract_event_version)
    REFERENCES hr.employee_contract_eligibility_event(
      company_id,employee_id,contract_id,event_version),
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_contract_shape_check
    CHECK ((source_kind='contract' AND contract_id IS NOT NULL
      AND contract_event_id IS NOT NULL AND contract_event_version IS NOT NULL
      AND contract_event_effective_on IS NOT NULL
      AND contract_eligibility='eligible')
      OR (source_kind<>'contract' AND contract_id IS NULL
      AND contract_event_id IS NULL AND contract_event_version IS NULL
      AND contract_event_effective_on IS NULL AND contract_eligibility IS NULL));

-- Contract and employee-group targets may have multiple equal-priority peer
-- provenance rows. Keep one row per rule for those kinds; all other kinds
-- retain the established single-source constraint.
DROP INDEX attendance_period_holiday_snapshot_single_source_kind_uq;
CREATE UNIQUE INDEX attendance_period_holiday_snapshot_single_source_kind_uq
  ON hr.attendance_period_holiday_snapshot_rule_source(
    company_id,close_event_id,employee_id,holiday_id,source_kind)
  WHERE source_kind NOT IN ('employee_group','contract');

CREATE OR REPLACE FUNCTION hr.attendance_period_holiday_snapshot_guard()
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
  JOIN hr.attendance_period p ON p.company_id=ev.company_id AND p.id=ev.period_id
  JOIN hr.attendance_period_holiday_snapshot_set ss
    ON ss.company_id=ev.company_id AND ss.period_id=ev.period_id
      AND ss.close_event_id=ev.id AND ss.employee_id=NEW.employee_id
  WHERE ev.company_id=NEW.company_id AND ev.period_id=NEW.period_id
    AND ev.id=NEW.close_event_id;
  IF NOT FOUND OR close_event<>'closed' OR snapshot_version IS DISTINCT FROM 1
      OR close_actor<>NEW.created_by THEN
    RAISE EXCEPTION 'holiday snapshot close event mismatch' USING ERRCODE='P0409';
  END IF;
  IF set_branch IS DISTINCT FROM NEW.branch_id_at_close
      OR NOT NEW.holiday_id=ANY(expected_holiday_ids)
      OR NEW.holiday_on<period_start OR NEW.holiday_on>period_end THEN
    RAISE EXCEPTION 'holiday snapshot close scope mismatch' USING ERRCODE='P0409';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM hr.employee e WHERE e.company_id=NEW.company_id
      AND e.id=NEW.employee_id AND e.branch_id IS NOT DISTINCT FROM NEW.branch_id_at_close) THEN
    RAISE EXCEPTION 'holiday snapshot employee scope mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.employment_type_assignment_id_at_close IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.employee_employment_type_assignment a
    WHERE a.company_id=NEW.company_id AND a.id=NEW.employment_type_assignment_id_at_close
      AND a.employee_id=NEW.employee_id
      AND a.employment_type_id=NEW.employment_type_id_at_close
      AND a.effective_from=NEW.employment_type_effective_from_at_close
      AND a.effective_from<=NEW.holiday_on
      AND NOT EXISTS (SELECT 1 FROM hr.employee_employment_type_assignment newer
        WHERE newer.company_id=a.company_id AND newer.employee_id=a.employee_id
          AND newer.effective_from<=NEW.holiday_on
          AND (newer.effective_from,newer.created_at,newer.id)>
            (a.effective_from,a.created_at,a.id))) THEN
    RAISE EXCEPTION 'holiday snapshot employment type mismatch' USING ERRCODE='P0409';
  END IF;
  -- Missing eligibility history fails closed whenever a contract-targeted
  -- rule for an in-interval contract could contribute on this holiday date.
  IF EXISTS (
    SELECT 1 FROM hr.attendance_holiday_applicability_rule r
    JOIN hr.employee_contract c ON c.company_id=r.company_id
      AND c.employee_id=r.employee_id AND c.id=r.contract_id
    WHERE r.company_id=NEW.company_id AND r.employee_id=NEW.employee_id
      AND r.holiday_id=NEW.holiday_id AND r.contract_id IS NOT NULL
      AND r.effective_from<=NEW.holiday_on AND c.starts_on<=NEW.holiday_on
      AND (c.ends_on IS NULL OR c.ends_on>=NEW.holiday_on)
      AND NOT EXISTS (SELECT 1 FROM hr.attendance_holiday_applicability_rule direct
        WHERE direct.company_id=r.company_id AND direct.holiday_id=r.holiday_id
          AND direct.employee_id=r.employee_id AND direct.contract_id IS NULL
          AND direct.branch_id IS NULL AND direct.employment_type_id IS NULL
          AND direct.employee_group_id IS NULL
          AND direct.effective_from<=NEW.holiday_on)
      AND NOT EXISTS (SELECT 1 FROM hr.employee_contract_eligibility_event ev
        WHERE ev.company_id=r.company_id AND ev.employee_id=r.employee_id
          AND ev.contract_id=r.contract_id AND ev.effective_on<=NEW.holiday_on)
  ) THEN
    RAISE EXCEPTION 'contract eligibility is unknown for applicable holiday scope'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.rule_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.id=NEW.rule_id
      AND r.holiday_id=NEW.holiday_id AND r.effective_from=NEW.rule_effective_from
      AND r.applicability=NEW.applicability
      AND ((NEW.applicability_source='employee' AND r.employee_id=NEW.employee_id
          AND r.contract_id IS NULL AND r.branch_id IS NULL
          AND r.employment_type_id IS NULL AND r.employee_group_id IS NULL)
        OR (NEW.applicability_source='branch' AND r.branch_id=NEW.branch_id_at_close
          AND r.employee_id IS NULL AND r.contract_id IS NULL
          AND r.employment_type_id IS NULL AND r.employee_group_id IS NULL)
        OR (NEW.applicability_source='employment_type'
          AND r.employment_type_id=NEW.employment_type_id_at_close
          AND r.branch_id IS NULL AND r.employee_id IS NULL AND r.contract_id IS NULL
          AND r.employee_group_id IS NULL)
        OR (NEW.applicability_source='contract' AND r.employee_id=NEW.employee_id
          AND r.contract_id IS NOT NULL AND r.branch_id IS NULL
          AND r.employment_type_id IS NULL AND r.employee_group_id IS NULL))
  ) THEN
    RAISE EXCEPTION 'holiday snapshot rule scope mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_period_holiday_snapshot_guard() FROM PUBLIC;

-- Readers lacking sensitive permission must not silently lose an applicable
-- contract rule through RLS and fall back to a different equal-priority rule.
-- A direct employee rule retains its established higher priority.
CREATE FUNCTION hr.attendance_has_hidden_contract_holiday_rule(
  p_company_id uuid,p_employee_ids uuid[],p_from date,p_to date
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT p_company_id IS NOT NULL AND p_employee_ids IS NOT NULL
    AND p_from IS NOT NULL AND p_to IS NOT NULL AND p_from<=p_to
    AND NOT hr.can_access(p_company_id,'employee.read_sensitive')
    AND EXISTS (
      SELECT 1 FROM unnest(p_employee_ids) scoped(employee_id)
      JOIN hr.employee e ON e.company_id=p_company_id AND e.id=scoped.employee_id
      JOIN hr.attendance_company_holiday h ON h.company_id=p_company_id
        AND h.holiday_on BETWEEN p_from AND p_to
        AND (h.archived_at IS NULL OR h.holiday_on<=
          (h.archived_at AT TIME ZONE 'Asia/Beirut')::date)
      JOIN hr.attendance_holiday_applicability_rule r
        ON r.company_id=p_company_id AND r.employee_id=e.id
        AND r.contract_id IS NOT NULL AND r.holiday_id=h.id
        AND r.effective_from<=h.holiday_on
      JOIN hr.employee_contract c ON c.company_id=r.company_id
        AND c.employee_id=r.employee_id AND c.id=r.contract_id
      WHERE hr.attendance_employee_has_access(
          p_company_id,e.id,'employee.read_sensitive')
        AND c.starts_on<=h.holiday_on
        AND (c.ends_on IS NULL OR c.ends_on>=h.holiday_on)
        AND NOT EXISTS (
          SELECT 1 FROM hr.attendance_holiday_applicability_rule direct
          WHERE direct.company_id=p_company_id AND direct.employee_id=e.id
            AND direct.holiday_id=h.id AND direct.contract_id IS NULL
            AND direct.branch_id IS NULL AND direct.employment_type_id IS NULL
            AND direct.employee_group_id IS NULL
            AND direct.effective_from<=h.holiday_on)
        AND COALESCE((SELECT ev.eligibility
          FROM hr.employee_contract_eligibility_event ev
          WHERE ev.company_id=c.company_id AND ev.employee_id=c.employee_id
            AND ev.contract_id=c.id AND ev.effective_on<=h.holiday_on
          ORDER BY ev.effective_on DESC,ev.event_version DESC LIMIT 1),
          'unknown')<>'ineligible'
    )
$$;
REVOKE ALL ON FUNCTION hr.attendance_has_hidden_contract_holiday_rule(
  uuid,uuid[],date,date) FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.attendance_has_hidden_contract_holiday_rule(uuid,uuid[],date,date) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.attendance_has_hidden_contract_holiday_rule(uuid,uuid[],date,date) TO hr_dev_api';
  END IF;
END
$$;

CREATE OR REPLACE FUNCTION hr.attendance_period_holiday_snapshot_rule_source_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE snapshot_source text; expected_sources smallint; snapshot_branch uuid;
  snapshot_type uuid; snapshot_applicability text; snapshot_actor uuid;
  snapshot_holiday_on date; snapshot_rule_id uuid; snapshot_rule_effective date;
  target_holiday uuid; target_branch uuid; target_employee uuid;
  target_contract uuid; target_type uuid; target_group uuid;
  target_effective date; target_applicability text;
  latest_rule_id uuid; latest_effective date; latest_event_id bigint;
  latest_event_version integer; latest_event_date date; latest_event_value text;
  contract_start date; contract_end date; assignment_active boolean;
  assignment_effective date; assignment_group uuid; latest_assignment uuid;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'holiday snapshot source actor mismatch' USING ERRCODE='42501';
  END IF;
  SELECT s.applicability_source,s.expected_rule_source_count,s.branch_id_at_close,
    s.employment_type_id_at_close,s.applicability,s.created_by,s.holiday_on,
    s.rule_id,s.rule_effective_from
  INTO snapshot_source,expected_sources,snapshot_branch,snapshot_type,
    snapshot_applicability,snapshot_actor,snapshot_holiday_on,snapshot_rule_id,
    snapshot_rule_effective
  FROM hr.attendance_period_holiday_snapshot s
  WHERE s.company_id=NEW.company_id AND s.close_event_id=NEW.close_event_id
    AND s.employee_id=NEW.employee_id AND s.holiday_id=NEW.holiday_id FOR SHARE;
  IF NOT FOUND OR expected_sources IS NULL OR expected_sources=0
      OR snapshot_actor IS DISTINCT FROM NEW.created_by THEN
    RAISE EXCEPTION 'holiday snapshot source parent mismatch' USING ERRCODE='P0409';
  END IF;
  IF NOT ((snapshot_source='combined' AND
      NEW.source_kind IN ('branch','employment_type','employee_group','contract'))
      OR snapshot_source=NEW.source_kind) THEN
    RAISE EXCEPTION 'holiday snapshot source kind mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT r.holiday_id,r.branch_id,r.employee_id,r.contract_id,
    r.employment_type_id,r.employee_group_id,r.effective_from,r.applicability
  INTO target_holiday,target_branch,target_employee,target_contract,
    target_type,target_group,target_effective,target_applicability
  FROM hr.attendance_holiday_applicability_rule r
  WHERE r.company_id=NEW.company_id AND r.id=NEW.rule_id;
  IF NOT FOUND OR target_holiday IS DISTINCT FROM NEW.holiday_id
      OR target_effective IS DISTINCT FROM NEW.effective_from
      OR target_applicability IS DISTINCT FROM NEW.applicability
      OR target_applicability IS DISTINCT FROM snapshot_applicability
      OR target_effective>snapshot_holiday_on
      OR (NEW.source_kind='branch' AND (target_branch IS DISTINCT FROM snapshot_branch
        OR target_employee IS NOT NULL OR target_contract IS NOT NULL
        OR target_type IS NOT NULL OR target_group IS NOT NULL))
      OR (NEW.source_kind='employee' AND (target_employee IS DISTINCT FROM NEW.employee_id
        OR target_branch IS NOT NULL OR target_contract IS NOT NULL
        OR target_type IS NOT NULL OR target_group IS NOT NULL))
      OR (NEW.source_kind='employment_type' AND (snapshot_type IS NULL
        OR target_type IS DISTINCT FROM snapshot_type OR target_branch IS NOT NULL
        OR target_employee IS NOT NULL OR target_contract IS NOT NULL
        OR target_group IS NOT NULL))
      OR (NEW.source_kind='employee_group' AND (NEW.employee_group_id IS NULL
        OR target_group IS DISTINCT FROM NEW.employee_group_id OR target_branch IS NOT NULL
        OR target_employee IS NOT NULL OR target_contract IS NOT NULL
        OR target_type IS NOT NULL))
      OR (NEW.source_kind='contract' AND (target_employee IS DISTINCT FROM NEW.employee_id
        OR target_contract IS DISTINCT FROM NEW.contract_id OR target_branch IS NOT NULL
        OR target_type IS NOT NULL OR target_group IS NOT NULL)) THEN
    RAISE EXCEPTION 'holiday snapshot source rule mismatch' USING ERRCODE='P0409';
  END IF;
  IF snapshot_source NOT IN ('combined','employee_group')
      AND NOT (snapshot_source='contract' AND expected_sources>1) AND
      (snapshot_rule_id IS DISTINCT FROM NEW.rule_id
      OR snapshot_rule_effective IS DISTINCT FROM NEW.effective_from) THEN
    RAISE EXCEPTION 'holiday snapshot scalar/source provenance mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.source_kind='branch' THEN
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.branch_id=snapshot_branch AND r.employee_id IS NULL
      AND r.contract_id IS NULL AND r.employment_type_id IS NULL
      AND r.employee_group_id IS NULL AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  ELSIF NEW.source_kind='employee' THEN
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.employee_id=NEW.employee_id AND r.contract_id IS NULL
      AND r.branch_id IS NULL AND r.employment_type_id IS NULL
      AND r.employee_group_id IS NULL AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  ELSIF NEW.source_kind='employment_type' THEN
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.employment_type_id=snapshot_type AND r.branch_id IS NULL
      AND r.employee_id IS NULL AND r.contract_id IS NULL
      AND r.employee_group_id IS NULL AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  ELSIF NEW.source_kind='employee_group' THEN
    SELECT a.employee_group_id,a.effective_from,a.membership_active
      INTO assignment_group,assignment_effective,assignment_active
    FROM hr.employee_group_assignment a
    WHERE a.company_id=NEW.company_id AND a.id=NEW.employee_group_assignment_id
      AND a.employee_id=NEW.employee_id;
    IF assignment_group IS DISTINCT FROM NEW.employee_group_id
        OR assignment_active IS DISTINCT FROM true
        OR assignment_effective IS DISTINCT FROM NEW.membership_effective_from THEN
      RAISE EXCEPTION 'holiday snapshot group assignment mismatch' USING ERRCODE='P0409';
    END IF;
    SELECT a.id INTO latest_assignment FROM hr.employee_group_assignment a
    WHERE a.company_id=NEW.company_id AND a.employee_id=NEW.employee_id
      AND a.employee_group_id=NEW.employee_group_id AND a.effective_from<=snapshot_holiday_on
    ORDER BY a.effective_from DESC,a.created_at DESC,a.id DESC LIMIT 1;
    IF NEW.membership_effective_from>snapshot_holiday_on
        OR latest_assignment IS DISTINCT FROM NEW.employee_group_assignment_id THEN
      RAISE EXCEPTION 'holiday snapshot group membership is not effective' USING ERRCODE='P0409';
    END IF;
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.employee_group_id=NEW.employee_group_id AND r.branch_id IS NULL
      AND r.employee_id IS NULL AND r.contract_id IS NULL
      AND r.employment_type_id IS NULL AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  ELSE
    SELECT c.starts_on,c.ends_on INTO contract_start,contract_end
    FROM hr.employee_contract c WHERE c.company_id=NEW.company_id
      AND c.employee_id=NEW.employee_id AND c.id=NEW.contract_id;
    IF NOT FOUND OR snapshot_holiday_on<contract_start
        OR (contract_end IS NOT NULL AND snapshot_holiday_on>contract_end) THEN
      RAISE EXCEPTION 'holiday contract source outside inclusive contract interval'
        USING ERRCODE='P0409';
    END IF;
    SELECT ev.id,ev.event_version,ev.effective_on,ev.eligibility
      INTO latest_event_id,latest_event_version,latest_event_date,latest_event_value
    FROM hr.employee_contract_eligibility_event ev
    WHERE ev.company_id=NEW.company_id AND ev.employee_id=NEW.employee_id
      AND ev.contract_id=NEW.contract_id AND ev.effective_on<=snapshot_holiday_on
    ORDER BY ev.effective_on DESC,ev.event_version DESC LIMIT 1;
    IF NOT FOUND OR latest_event_id IS DISTINCT FROM NEW.contract_event_id
        OR latest_event_version IS DISTINCT FROM NEW.contract_event_version
        OR latest_event_date IS DISTINCT FROM NEW.contract_event_effective_on
        OR latest_event_value IS DISTINCT FROM NEW.contract_eligibility
        OR latest_event_value IS DISTINCT FROM 'eligible' THEN
      RAISE EXCEPTION 'contract source is not explicitly eligible as of holiday date'
        USING ERRCODE='P0409';
    END IF;
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.employee_id=NEW.employee_id AND r.contract_id=NEW.contract_id
      AND r.branch_id IS NULL AND r.employment_type_id IS NULL
      AND r.employee_group_id IS NULL AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  END IF;
  IF latest_rule_id IS DISTINCT FROM NEW.rule_id
      OR latest_effective IS DISTINCT FROM NEW.effective_from THEN
    RAISE EXCEPTION 'holiday snapshot source is not latest scoped rule' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_period_holiday_snapshot_rule_source_guard() FROM PUBLIC;
