-- Company-scoped employee groups with immutable, effective-dated membership
-- events. A later event for a group determines membership on each date.
CREATE TABLE hr.employee_group (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  code text NOT NULL CHECK (code ~ '^[A-Z0-9_-]{2,20}$'),
  name_ar text NOT NULL CHECK (length(trim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(trim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(trim(name_fr)) BETWEEN 1 AND 160),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  archived_at timestamptz,
  UNIQUE(company_id,id),
  UNIQUE(company_id,code)
);
ALTER TABLE hr.employee_group ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_group_read ON hr.employee_group FOR SELECT USING (
  hr.can_access(company_id,'employee.read') OR
  hr.can_access(company_id,'employee.manage'));
CREATE POLICY employee_group_create ON hr.employee_group FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage') AND version=1 AND archived_at IS NULL);
CREATE POLICY employee_group_edit ON hr.employee_group FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage') AND archived_at IS NULL)
  WITH CHECK (hr.can_access(company_id,'employee.manage'));

CREATE TABLE hr.employee_group_assignment (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  employee_group_id uuid NOT NULL,
  group_code text NOT NULL CHECK (group_code ~ '^[A-Z0-9_-]{2,20}$'),
  group_name_ar text NOT NULL CHECK (length(trim(group_name_ar)) BETWEEN 1 AND 160),
  group_name_en text NOT NULL CHECK (length(trim(group_name_en)) BETWEEN 1 AND 160),
  group_name_fr text NOT NULL CHECK (length(trim(group_name_fr)) BETWEEN 1 AND 160),
  membership_active boolean NOT NULL,
  effective_from date NOT NULL,
  employee_version integer NOT NULL CHECK (employee_version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,employee_id,employee_group_id,effective_from),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_group_id) REFERENCES hr.employee_group(company_id,id)
);
CREATE INDEX employee_group_assignment_timeline_idx
  ON hr.employee_group_assignment(
    company_id,employee_id,employee_group_id,effective_from DESC,created_at DESC);
CREATE INDEX employee_group_assignment_member_lookup_idx
  ON hr.employee_group_assignment(
    company_id,employee_group_id,employee_id,effective_from DESC);
ALTER TABLE hr.employee_group_assignment ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_group_assignment_read ON hr.employee_group_assignment
  FOR SELECT USING (
    hr.can_access(company_id,'employee.read') OR
    hr.can_access(company_id,'employee.manage') OR
    hr.can_access(company_id,'employee.read_sensitive') OR
    hr.employee_has_access(company_id,employee_id,'employee.read') OR
    hr.employee_has_access(company_id,employee_id,'employee.manage') OR
    hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY employee_group_assignment_append ON hr.employee_group_assignment
  FOR INSERT WITH CHECK (
    hr.can_access(company_id,'employee.manage') AND created_by=hr.actor_id());

CREATE FUNCTION hr.guard_employee_group_assignment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE group_archived timestamptz; employee_archived timestamptz;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'employee group assignment actor mismatch' USING ERRCODE='42501';
    END IF;
    SELECT archived_at INTO group_archived FROM hr.employee_group
      WHERE company_id=NEW.company_id AND id=NEW.employee_group_id FOR SHARE;
    IF NOT FOUND OR (NEW.membership_active AND group_archived IS NOT NULL) THEN
      RAISE EXCEPTION 'employee group is unavailable' USING ERRCODE='P0409';
    END IF;
    SELECT archived_at INTO employee_archived FROM hr.employee
      WHERE company_id=NEW.company_id AND id=NEW.employee_id FOR SHARE;
    IF NOT FOUND OR employee_archived IS NOT NULL THEN
      RAISE EXCEPTION 'employee is unavailable' USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'employee group assignments are immutable' USING ERRCODE='P0409';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_group_assignment() FROM PUBLIC;
CREATE TRIGGER employee_group_assignment_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_group_assignment
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_group_assignment();

-- Materialize group selectors from immutable leave policy JSON so they have
-- same-company foreign keys and cannot silently point at another tenant.
CREATE TABLE hr.company_leave_balance_policy_employee_group_rule (
  company_id uuid NOT NULL,
  policy_id uuid NOT NULL,
  rule_id uuid NOT NULL,
  employee_group_id uuid NOT NULL,
  PRIMARY KEY(company_id,policy_id,rule_id),
  FOREIGN KEY(company_id,policy_id)
    REFERENCES hr.company_leave_balance_policy(company_id,id),
  FOREIGN KEY(company_id,employee_group_id)
    REFERENCES hr.employee_group(company_id,id)
);
CREATE INDEX company_leave_balance_policy_group_target_idx
  ON hr.company_leave_balance_policy_employee_group_rule(
    company_id,employee_group_id,policy_id);
ALTER TABLE hr.company_leave_balance_policy_employee_group_rule ENABLE ROW LEVEL SECURITY;
CREATE POLICY company_leave_balance_policy_group_target_read
  ON hr.company_leave_balance_policy_employee_group_rule FOR SELECT USING (
    hr.can_access(company_id,'employee.read_sensitive'));
REVOKE INSERT,UPDATE,DELETE ON hr.company_leave_balance_policy_employee_group_rule FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE ON hr.company_leave_balance_policy_employee_group_rule FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE ON hr.company_leave_balance_policy_employee_group_rule FROM hr_dev_api';
  END IF;
END
$$;

CREATE FUNCTION hr.index_leave_balance_policy_employee_group_rules()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE rule jsonb; selector jsonb; target_group uuid; target_rule uuid;
BEGIN
  IF jsonb_typeof(NEW.configuration->'rules') IS DISTINCT FROM 'array' THEN
    RETURN NEW;
  END IF;
  FOR rule IN SELECT value FROM jsonb_array_elements(NEW.configuration->'rules')
  LOOP
    selector:=rule->'selector';
    IF selector->>'kind'='employee_group' THEN
      BEGIN
        target_group:=(selector->>'id')::uuid;
        target_rule:=(rule->>'rule_id')::uuid;
      EXCEPTION WHEN invalid_text_representation THEN
        RAISE EXCEPTION 'leave balance employee group target is invalid'
          USING ERRCODE='22023';
      END;
      IF NOT EXISTS (SELECT 1 FROM hr.employee_group g
          WHERE g.company_id=NEW.company_id AND g.id=target_group
            AND g.archived_at IS NULL) THEN
        RAISE EXCEPTION 'leave balance employee group target is unavailable'
          USING ERRCODE='P0409';
      END IF;
      INSERT INTO hr.company_leave_balance_policy_employee_group_rule(
        company_id,policy_id,rule_id,employee_group_id)
      VALUES(NEW.company_id,NEW.id,target_rule,target_group);
    END IF;
  END LOOP;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.index_leave_balance_policy_employee_group_rules() FROM PUBLIC;
CREATE TRIGGER company_leave_balance_policy_employee_group_rule_index
  AFTER INSERT ON hr.company_leave_balance_policy
  FOR EACH ROW EXECUTE FUNCTION hr.index_leave_balance_policy_employee_group_rules();

-- Holiday rules can target one employee group; close snapshots retain the
-- exact effective membership event and rule provenance.
ALTER TABLE hr.attendance_holiday_applicability_rule
  ADD COLUMN employee_group_id uuid,
  DROP CONSTRAINT attendance_holiday_rule_exactly_one_target_check,
  ADD CONSTRAINT attendance_holiday_rule_exactly_one_target_check
    CHECK (num_nonnulls(branch_id,employee_id,employment_type_id,employee_group_id)=1),
  ADD CONSTRAINT attendance_holiday_rule_employee_group_fk
    FOREIGN KEY(company_id,employee_group_id)
    REFERENCES hr.employee_group(company_id,id);
CREATE UNIQUE INDEX attendance_holiday_rule_group_effective_uq
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,employee_group_id,effective_from)
  WHERE employee_group_id IS NOT NULL;
CREATE INDEX attendance_holiday_rule_group_lookup_idx
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,employee_group_id,effective_from DESC)
  WHERE employee_group_id IS NOT NULL;

CREATE FUNCTION hr.attendance_employee_group_is_active(
  p_company_id uuid,p_employee_group_id uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_company_id IS NOT NULL AND p_employee_group_id IS NOT NULL
    AND hr.can_access(p_company_id,'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.employee_group g
      WHERE g.company_id=p_company_id AND g.id=p_employee_group_id
        AND g.archived_at IS NULL)
$$;
REVOKE ALL ON FUNCTION hr.attendance_employee_group_is_active(uuid,uuid) FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.attendance_employee_group_is_active(uuid,uuid) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.attendance_employee_group_is_active(uuid,uuid) TO hr_dev_api';
  END IF;
END
$$;

-- A branch-scoped reader without sensitive access must fail closed when a
-- group-targeted rule may apply but RLS hides its rule row.
CREATE FUNCTION hr.attendance_has_hidden_group_holiday_rule(
  p_company_id uuid,p_employee_ids uuid[],p_from date,p_to date
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_company_id IS NOT NULL AND p_employee_ids IS NOT NULL
    AND p_from IS NOT NULL AND p_to IS NOT NULL AND p_from<=p_to
    AND NOT hr.can_access(p_company_id,'employee.read_sensitive')
    AND EXISTS (
      SELECT 1
      FROM unnest(p_employee_ids) scoped(employee_id)
      JOIN hr.employee e ON e.company_id=p_company_id AND e.id=scoped.employee_id
      JOIN hr.attendance_company_holiday h ON h.company_id=p_company_id
        AND h.holiday_on BETWEEN p_from AND p_to
        AND (h.archived_at IS NULL OR h.holiday_on<=
          (h.archived_at AT TIME ZONE 'Asia/Beirut')::date)
      WHERE hr.attendance_employee_has_access(
          p_company_id,e.id,'employee.read_sensitive')
        AND NOT EXISTS (
          SELECT 1 FROM hr.attendance_holiday_applicability_rule direct_rule
          WHERE direct_rule.company_id=p_company_id
            AND direct_rule.holiday_id=h.id AND direct_rule.employee_id=e.id
            AND direct_rule.effective_from<=h.holiday_on)
        AND EXISTS (
          SELECT 1
          FROM hr.employee_group_assignment a
          JOIN hr.attendance_holiday_applicability_rule r
            ON r.company_id=a.company_id AND r.employee_group_id=a.employee_group_id
            AND r.holiday_id=h.id AND r.effective_from<=h.holiday_on
          WHERE a.company_id=p_company_id AND a.employee_id=e.id
            AND a.effective_from<=h.holiday_on AND a.membership_active
            AND NOT EXISTS (
              SELECT 1 FROM hr.employee_group_assignment newer
              WHERE newer.company_id=a.company_id AND newer.employee_id=a.employee_id
                AND newer.employee_group_id=a.employee_group_id
                AND newer.effective_from<=h.holiday_on
                AND (newer.effective_from,newer.created_at,newer.id)>
                    (a.effective_from,a.created_at,a.id)))
    )
$$;
REVOKE ALL ON FUNCTION hr.attendance_has_hidden_group_holiday_rule(
  uuid,uuid[],date,date) FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.attendance_has_hidden_group_holiday_rule(uuid,uuid[],date,date) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.attendance_has_hidden_group_holiday_rule(uuid,uuid[],date,date) TO hr_dev_api';
  END IF;
END
$$;

DROP POLICY attendance_holiday_rule_read ON hr.attendance_holiday_applicability_rule;
CREATE POLICY attendance_holiday_rule_read
  ON hr.attendance_holiday_applicability_rule FOR SELECT USING (
    (branch_id IS NOT NULL AND hr.attendance_branch_access(
      company_id,branch_id,'employee.read_sensitive'))
    OR (employee_id IS NOT NULL AND hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive'))
    OR ((employment_type_id IS NOT NULL OR employee_group_id IS NOT NULL)
      AND hr.can_access(company_id,'employee.read_sensitive')));

DROP POLICY attendance_holiday_rule_insert ON hr.attendance_holiday_applicability_rule;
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
      OR (employee_id IS NOT NULL AND hr.attendance_employee_write_access(
          attendance_holiday_applicability_rule.company_id,employee_id,'employee.manage')
        AND hr.attendance_employee_has_access(
          attendance_holiday_applicability_rule.company_id,employee_id,'employee.read_sensitive')
        AND EXISTS (SELECT 1 FROM hr.employee e
          WHERE e.company_id=attendance_holiday_applicability_rule.company_id
            AND e.id=attendance_holiday_applicability_rule.employee_id
            AND e.archived_at IS NULL))
      OR (employment_type_id IS NOT NULL AND hr.can_access(
          attendance_holiday_applicability_rule.company_id,'employee.manage')
        AND hr.can_access(attendance_holiday_applicability_rule.company_id,'employee.read_sensitive')
        AND hr.attendance_employment_type_is_active(
          attendance_holiday_applicability_rule.company_id,employment_type_id))
      OR (employee_group_id IS NOT NULL AND hr.can_access(
          attendance_holiday_applicability_rule.company_id,'employee.manage')
        AND hr.can_access(attendance_holiday_applicability_rule.company_id,'employee.read_sensitive')
        AND hr.attendance_employee_group_is_active(
          attendance_holiday_applicability_rule.company_id,employee_group_id))));

ALTER TABLE hr.attendance_period_holiday_snapshot
  DROP CONSTRAINT attendance_period_holiday_snapshot_applicability_source_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_applicability_source_check
    CHECK (applicability_source IN
      ('company','branch','employee','employment_type','employee_group','combined')),
  DROP CONSTRAINT attendance_period_holiday_snapshot_scalar_rule_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_scalar_rule_check
    CHECK ((applicability_source IN ('company','combined','employee_group')) =
      (rule_id IS NULL)),
  DROP CONSTRAINT attendance_period_holiday_snapshot_type_source_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_type_source_check
    CHECK (applicability_source<>'employment_type' OR
      employment_type_assignment_id_at_close IS NOT NULL),
  DROP CONSTRAINT attendance_period_holiday_snapshot_rule_source_count_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_rule_source_count_check
    CHECK (expected_rule_source_count IS NULL OR
      expected_rule_source_count BETWEEN 0 AND 512),
  DROP CONSTRAINT attendance_period_holiday_snapshot_source_count_shape_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_count_shape_check
    CHECK (expected_rule_source_count IS NULL OR
      (applicability_source='company' AND expected_rule_source_count=0) OR
      (applicability_source='combined' AND expected_rule_source_count>=2) OR
      (applicability_source='employee_group' AND expected_rule_source_count>=1) OR
      (applicability_source IN ('branch','employee','employment_type')
        AND expected_rule_source_count=1));

ALTER TABLE hr.attendance_period_holiday_snapshot_rule_source
  DROP CONSTRAINT attendance_period_holiday_snapshot_rule_source_source_kind_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_rule_source_source_kind_check
    CHECK (source_kind IN ('branch','employee','employment_type','employee_group')),
  ADD COLUMN employee_group_id uuid,
  ADD COLUMN employee_group_assignment_id uuid,
  ADD COLUMN membership_effective_from date,
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_group_fk
    FOREIGN KEY(company_id,employee_group_id)
    REFERENCES hr.employee_group(company_id,id),
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_group_assignment_fk
    FOREIGN KEY(company_id,employee_group_assignment_id)
    REFERENCES hr.employee_group_assignment(company_id,id),
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_group_shape_check
    CHECK ((source_kind='employee_group' AND employee_group_id IS NOT NULL
      AND employee_group_assignment_id IS NOT NULL
      AND membership_effective_from IS NOT NULL)
      OR (source_kind<>'employee_group' AND employee_group_id IS NULL
      AND employee_group_assignment_id IS NULL AND membership_effective_from IS NULL));

DO $$
DECLARE constraint_name text;
BEGIN
  SELECT c.conname INTO constraint_name
  FROM pg_constraint c
  WHERE c.conrelid='hr.attendance_period_holiday_snapshot_rule_source'::regclass
    AND c.contype='u'
    AND pg_get_constraintdef(c.oid) LIKE 'UNIQUE (company_id, close_event_id, employee_id, holiday_id, source_kind)%';
  IF constraint_name IS NOT NULL THEN
    EXECUTE format('ALTER TABLE hr.attendance_period_holiday_snapshot_rule_source DROP CONSTRAINT %I',constraint_name);
  END IF;
END
$$;
CREATE UNIQUE INDEX attendance_period_holiday_snapshot_single_source_kind_uq
  ON hr.attendance_period_holiday_snapshot_rule_source(
    company_id,close_event_id,employee_id,holiday_id,source_kind)
  WHERE source_kind<>'employee_group';

CREATE OR REPLACE FUNCTION hr.attendance_period_holiday_snapshot_rule_source_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  snapshot_source text; expected_sources smallint; snapshot_branch uuid;
  snapshot_type uuid; snapshot_applicability text;
  snapshot_actor uuid; snapshot_holiday_on date; snapshot_rule_id uuid;
  snapshot_rule_effective date; target_holiday uuid; target_branch uuid;
  target_employee uuid; target_type uuid; target_group uuid;
  target_effective date; target_applicability text;
  latest_rule_id uuid; latest_effective date; assignment_active boolean;
  assignment_effective date; assignment_group uuid; latest_assignment uuid;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'holiday snapshot source actor mismatch' USING ERRCODE='42501';
  END IF;
  SELECT s.applicability_source,s.expected_rule_source_count,s.branch_id_at_close,
    s.employment_type_id_at_close,
    s.applicability,s.created_by,s.holiday_on,s.rule_id,s.rule_effective_from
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
      NEW.source_kind IN ('branch','employment_type','employee_group'))
      OR snapshot_source=NEW.source_kind) THEN
    RAISE EXCEPTION 'holiday snapshot source kind mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT r.holiday_id,r.branch_id,r.employee_id,r.employment_type_id,
    r.employee_group_id,r.effective_from,r.applicability
  INTO target_holiday,target_branch,target_employee,target_type,target_group,
    target_effective,target_applicability
  FROM hr.attendance_holiday_applicability_rule r
  WHERE r.company_id=NEW.company_id AND r.id=NEW.rule_id;
  IF NOT FOUND OR target_holiday IS DISTINCT FROM NEW.holiday_id
      OR target_effective IS DISTINCT FROM NEW.effective_from
      OR target_applicability IS DISTINCT FROM NEW.applicability
      OR target_applicability IS DISTINCT FROM snapshot_applicability
      OR target_effective>snapshot_holiday_on
      OR (NEW.source_kind='branch' AND (target_branch IS DISTINCT FROM snapshot_branch
        OR target_employee IS NOT NULL OR target_type IS NOT NULL OR target_group IS NOT NULL))
      OR (NEW.source_kind='employee' AND (target_employee IS DISTINCT FROM NEW.employee_id
        OR target_branch IS NOT NULL OR target_type IS NOT NULL OR target_group IS NOT NULL))
      OR (NEW.source_kind='employment_type' AND (snapshot_type IS NULL
        OR target_type IS DISTINCT FROM snapshot_type OR target_branch IS NOT NULL
        OR target_employee IS NOT NULL OR target_group IS NOT NULL))
      OR (NEW.source_kind='employee_group' AND (NEW.employee_group_id IS NULL
        OR target_group IS DISTINCT FROM NEW.employee_group_id OR target_branch IS NOT NULL
        OR target_employee IS NOT NULL OR target_type IS NOT NULL)) THEN
    RAISE EXCEPTION 'holiday snapshot source rule mismatch' USING ERRCODE='P0409';
  END IF;
  IF snapshot_source NOT IN ('combined','employee_group') AND
      (snapshot_rule_id IS DISTINCT FROM NEW.rule_id
      OR snapshot_rule_effective IS DISTINCT FROM NEW.effective_from) THEN
    RAISE EXCEPTION 'holiday snapshot scalar/source provenance mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.source_kind='branch' THEN
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.branch_id=snapshot_branch AND r.employee_id IS NULL
      AND r.employment_type_id IS NULL AND r.employee_group_id IS NULL
      AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  ELSIF NEW.source_kind='employee' THEN
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.employee_id=NEW.employee_id AND r.branch_id IS NULL
      AND r.employment_type_id IS NULL AND r.employee_group_id IS NULL
      AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  ELSIF NEW.source_kind='employment_type' THEN
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.employment_type_id=snapshot_type AND r.branch_id IS NULL
      AND r.employee_id IS NULL AND r.employee_group_id IS NULL
      AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  ELSE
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
    SELECT a.id INTO latest_assignment
    FROM hr.employee_group_assignment a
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
      AND r.employee_id IS NULL AND r.employment_type_id IS NULL
      AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  END IF;
  IF latest_rule_id IS DISTINCT FROM NEW.rule_id OR
      latest_effective IS DISTINCT FROM NEW.effective_from THEN
    RAISE EXCEPTION 'holiday snapshot source is not the latest scoped rule' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_period_holiday_snapshot_rule_source_guard() FROM PUBLIC;

