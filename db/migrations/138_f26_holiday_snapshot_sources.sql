-- Preserve every scoped rule that contributes to an immutable F26 close
-- snapshot, including equal-result branch + employment-type rule pairs.
ALTER TABLE hr.attendance_period_holiday_snapshot
  ADD COLUMN expected_rule_source_count smallint,
  ADD CONSTRAINT attendance_period_holiday_snapshot_rule_source_count_check
    CHECK (expected_rule_source_count IS NULL OR
      expected_rule_source_count BETWEEN 0 AND 2),
  -- Historical rows predate source counts. NOT VALID preserves them while
  -- PostgreSQL still enforces a non-NULL count on every new snapshot row.
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_count_new_check
    CHECK (expected_rule_source_count IS NOT NULL) NOT VALID,
  DROP CONSTRAINT attendance_period_holiday_snapshot_applicability_source_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_applicability_source_check
    CHECK (applicability_source IN
      ('company','branch','employee','employment_type','combined')),
  DROP CONSTRAINT attendance_period_holiday_snapshot_check1,
  ADD CONSTRAINT attendance_period_holiday_snapshot_scalar_rule_check
    CHECK ((applicability_source IN ('company','combined')) = (rule_id IS NULL)),
  DROP CONSTRAINT attendance_period_holiday_snapshot_type_source_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_type_source_check
    CHECK (applicability_source NOT IN ('employment_type','combined') OR
      employment_type_assignment_id_at_close IS NOT NULL),
  ADD CONSTRAINT attendance_period_holiday_snapshot_source_count_shape_check
    CHECK (expected_rule_source_count IS NULL OR
      (applicability_source='company' AND expected_rule_source_count=0) OR
      (applicability_source='combined' AND expected_rule_source_count=2) OR
      (applicability_source IN ('branch','employee','employment_type')
        AND expected_rule_source_count=1));

CREATE TABLE hr.attendance_period_holiday_snapshot_rule_source (
  company_id uuid NOT NULL,
  close_event_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  holiday_id uuid NOT NULL,
  rule_id uuid NOT NULL,
  source_kind text NOT NULL CHECK
    (source_kind IN ('branch','employee','employment_type')),
  effective_from date NOT NULL,
  applicability text NOT NULL CHECK
    (applicability IN ('applicable','not_applicable')),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,close_event_id,employee_id,holiday_id,rule_id),
  UNIQUE(company_id,close_event_id,employee_id,holiday_id,source_kind),
  FOREIGN KEY(company_id,close_event_id,employee_id,holiday_id)
    REFERENCES hr.attendance_period_holiday_snapshot(
      company_id,close_event_id,employee_id,holiday_id),
  FOREIGN KEY(company_id,rule_id)
    REFERENCES hr.attendance_holiday_applicability_rule(company_id,id)
);
CREATE INDEX attendance_period_holiday_snapshot_rule_source_lookup_idx
  ON hr.attendance_period_holiday_snapshot_rule_source(
    company_id,employee_id,holiday_id,close_event_id);

CREATE FUNCTION hr.attendance_period_holiday_snapshot_rule_source_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  snapshot_source text;
  expected_sources smallint;
  snapshot_branch uuid;
  snapshot_type uuid;
  snapshot_applicability text;
  snapshot_actor uuid;
  snapshot_holiday_on date;
  snapshot_rule_id uuid;
  snapshot_rule_effective_from date;
  target_holiday uuid;
  target_branch uuid;
  target_employee uuid;
  target_type uuid;
  target_effective_from date;
  target_applicability text;
  latest_rule_id uuid;
  latest_effective_from date;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'holiday snapshot source actor mismatch'
      USING ERRCODE='42501';
  END IF;
  SELECT s.applicability_source,s.expected_rule_source_count,
    s.branch_id_at_close,s.employment_type_id_at_close,s.applicability,
    s.created_by,s.holiday_on,s.rule_id,s.rule_effective_from
  INTO snapshot_source,expected_sources,snapshot_branch,snapshot_type,
    snapshot_applicability,snapshot_actor,snapshot_holiday_on,
    snapshot_rule_id,snapshot_rule_effective_from
  FROM hr.attendance_period_holiday_snapshot s
  WHERE s.company_id=NEW.company_id AND s.close_event_id=NEW.close_event_id
    AND s.employee_id=NEW.employee_id AND s.holiday_id=NEW.holiday_id
  FOR SHARE;
  IF NOT FOUND OR expected_sources IS NULL OR expected_sources=0
      OR snapshot_actor IS DISTINCT FROM NEW.created_by THEN
    RAISE EXCEPTION 'holiday snapshot source parent mismatch'
      USING ERRCODE='P0409';
  END IF;
  IF NOT (
    (snapshot_source='combined' AND NEW.source_kind IN ('branch','employment_type'))
    OR snapshot_source=NEW.source_kind
  ) THEN
    RAISE EXCEPTION 'holiday snapshot source kind mismatch'
      USING ERRCODE='P0409';
  END IF;
  SELECT r.holiday_id,r.branch_id,r.employee_id,r.employment_type_id,
    r.effective_from,r.applicability
  INTO target_holiday,target_branch,target_employee,target_type,
    target_effective_from,target_applicability
  FROM hr.attendance_holiday_applicability_rule r
  WHERE r.company_id=NEW.company_id AND r.id=NEW.rule_id;
  IF NOT FOUND OR target_holiday IS DISTINCT FROM NEW.holiday_id
      OR target_effective_from IS DISTINCT FROM NEW.effective_from
      OR target_applicability IS DISTINCT FROM NEW.applicability
      OR target_applicability IS DISTINCT FROM snapshot_applicability
      OR target_effective_from>snapshot_holiday_on
      OR (NEW.source_kind='branch' AND
        (target_branch IS DISTINCT FROM snapshot_branch
          OR target_employee IS NOT NULL OR target_type IS NOT NULL))
      OR (NEW.source_kind='employee' AND
        (target_employee IS DISTINCT FROM NEW.employee_id
          OR target_branch IS NOT NULL OR target_type IS NOT NULL))
      OR (NEW.source_kind='employment_type' AND
        (snapshot_type IS NULL OR target_type IS DISTINCT FROM snapshot_type
          OR target_branch IS NOT NULL OR target_employee IS NOT NULL)) THEN
    RAISE EXCEPTION 'holiday snapshot source rule mismatch'
      USING ERRCODE='P0409';
  END IF;

  -- A single-source snapshot's child provenance must be the exact rule named
  -- by its scalar columns. For every source kind, also require the rule that
  -- was latest for that exact scope when this immutable snapshot was written.
  IF snapshot_source <> 'combined' AND
      (snapshot_rule_id IS DISTINCT FROM NEW.rule_id OR
       snapshot_rule_effective_from IS DISTINCT FROM NEW.effective_from) THEN
    RAISE EXCEPTION 'holiday snapshot scalar/source provenance mismatch'
      USING ERRCODE='P0409';
  END IF;

  IF NEW.source_kind='branch' THEN
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective_from
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.branch_id=snapshot_branch AND r.branch_id IS NOT NULL
      AND r.employee_id IS NULL AND r.employment_type_id IS NULL
      AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  ELSIF NEW.source_kind='employee' THEN
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective_from
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.employee_id=NEW.employee_id AND r.branch_id IS NULL
      AND r.employment_type_id IS NULL
      AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  ELSE
    SELECT r.id,r.effective_from INTO latest_rule_id,latest_effective_from
    FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.holiday_id=NEW.holiday_id
      AND r.employment_type_id=snapshot_type AND r.branch_id IS NULL
      AND r.employee_id IS NULL AND r.effective_from<=snapshot_holiday_on
    ORDER BY r.effective_from DESC,r.created_at DESC,r.id DESC LIMIT 1;
  END IF;
  IF latest_rule_id IS DISTINCT FROM NEW.rule_id OR
      latest_effective_from IS DISTINCT FROM NEW.effective_from THEN
    RAISE EXCEPTION 'holiday snapshot source is not the latest scoped rule'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION
  hr.attendance_period_holiday_snapshot_rule_source_guard() FROM PUBLIC;
CREATE TRIGGER attendance_period_holiday_snapshot_rule_source_guard_trg
  BEFORE INSERT ON hr.attendance_period_holiday_snapshot_rule_source
  FOR EACH ROW EXECUTE FUNCTION
    hr.attendance_period_holiday_snapshot_rule_source_guard();

CREATE FUNCTION hr.attendance_period_holiday_snapshot_rule_source_append_only()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'holiday snapshot sources are append only'
    USING ERRCODE='55000';
END
$$;
REVOKE ALL ON FUNCTION
  hr.attendance_period_holiday_snapshot_rule_source_append_only() FROM PUBLIC;
CREATE TRIGGER attendance_period_holiday_snapshot_rule_source_append_only_trg
  BEFORE UPDATE OR DELETE ON hr.attendance_period_holiday_snapshot_rule_source
  FOR EACH ROW EXECUTE FUNCTION
    hr.attendance_period_holiday_snapshot_rule_source_append_only();

ALTER TABLE hr.attendance_period_holiday_snapshot_rule_source ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_period_holiday_snapshot_rule_source_read
  ON hr.attendance_period_holiday_snapshot_rule_source FOR SELECT
  USING (hr.attendance_employee_has_access(
    company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY attendance_period_holiday_snapshot_rule_source_insert
  ON hr.attendance_period_holiday_snapshot_rule_source FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

REVOKE ALL ON TABLE hr.attendance_period_holiday_snapshot_rule_source FROM PUBLIC;
REVOKE UPDATE,DELETE ON hr.attendance_period_holiday_snapshot_rule_source FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.attendance_period_holiday_snapshot_rule_source TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.attendance_period_holiday_snapshot_rule_source FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.attendance_period_holiday_snapshot_rule_source TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.attendance_period_holiday_snapshot_rule_source FROM hr_dev_api';
  END IF;
END
$$;
