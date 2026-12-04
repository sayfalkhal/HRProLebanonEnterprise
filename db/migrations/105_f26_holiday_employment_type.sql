-- F26: allow an approved holiday decision to target an existing employment
-- type, resolved through the employee's immutable effective-dated assignments.

ALTER TABLE hr.attendance_holiday_applicability_rule
  ADD COLUMN employment_type_id uuid,
  DROP CONSTRAINT attendance_holiday_applicability_rule_check,
  ADD CONSTRAINT attendance_holiday_rule_exactly_one_target_check
    CHECK (num_nonnulls(branch_id,employee_id,employment_type_id)=1),
  ADD CONSTRAINT attendance_holiday_rule_employment_type_fk
    FOREIGN KEY(company_id,employment_type_id)
    REFERENCES hr.employment_type(company_id,id);

CREATE UNIQUE INDEX attendance_holiday_rule_type_effective_uq
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,employment_type_id,effective_from)
  WHERE employment_type_id IS NOT NULL;
CREATE INDEX attendance_holiday_rule_type_lookup_idx
  ON hr.attendance_holiday_applicability_rule(
    company_id,holiday_id,employment_type_id,effective_from DESC)
  WHERE employment_type_id IS NOT NULL;

DROP POLICY attendance_holiday_rule_read
  ON hr.attendance_holiday_applicability_rule;
CREATE POLICY attendance_holiday_rule_read
  ON hr.attendance_holiday_applicability_rule FOR SELECT
  USING (
    (branch_id IS NOT NULL AND hr.attendance_branch_access(
      company_id,branch_id,'employee.read_sensitive'))
    OR (employee_id IS NOT NULL AND hr.attendance_employee_has_access(
      company_id,employee_id,'employee.read_sensitive'))
    OR (employment_type_id IS NOT NULL AND hr.can_access(
      company_id,'employee.read_sensitive'))
  );

DROP POLICY attendance_holiday_rule_insert
  ON hr.attendance_holiday_applicability_rule;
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
      CASE
        WHEN attendance_holiday_applicability_rule.branch_id IS NOT NULL
          THEN ARRAY[attendance_holiday_applicability_rule.branch_id]
        WHEN attendance_holiday_applicability_rule.employee_id IS NOT NULL
          THEN (SELECT CASE WHEN e.branch_id IS NULL THEN NULL::uuid[]
            ELSE ARRAY[e.branch_id] END
            FROM hr.employee e
            WHERE e.company_id=attendance_holiday_applicability_rule.company_id
              AND e.id=attendance_holiday_applicability_rule.employee_id)
        ELSE NULL::uuid[]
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
      OR (employment_type_id IS NOT NULL
        AND hr.can_access(company_id,'employee.manage')
        AND hr.can_access(company_id,'employee.read_sensitive')
        AND EXISTS (
          SELECT 1 FROM hr.employment_type t
          WHERE t.company_id=attendance_holiday_applicability_rule.company_id
            AND t.id=attendance_holiday_applicability_rule.employment_type_id
            AND t.archived_at IS NULL
        ))
    )
  );

ALTER TABLE hr.attendance_period_holiday_snapshot
  DROP CONSTRAINT attendance_period_holiday_snapshot_applicability_source_check,
  ADD CONSTRAINT attendance_period_holiday_snapshot_applicability_source_check
    CHECK (applicability_source IN
      ('company','branch','employee','employment_type')),
  ADD COLUMN employment_type_id_at_close uuid,
  ADD COLUMN employment_type_assignment_id_at_close uuid,
  ADD COLUMN employment_type_effective_from_at_close date,
  ADD CONSTRAINT attendance_period_holiday_snapshot_type_fk
    FOREIGN KEY(company_id,employment_type_id_at_close)
    REFERENCES hr.employment_type(company_id,id),
  ADD CONSTRAINT attendance_period_holiday_snapshot_type_assignment_fk
    FOREIGN KEY(company_id,employment_type_assignment_id_at_close)
    REFERENCES hr.employee_employment_type_assignment(company_id,id),
  ADD CONSTRAINT attendance_period_holiday_snapshot_type_assignment_shape_check
    CHECK (
      (employment_type_id_at_close IS NULL
        AND employment_type_assignment_id_at_close IS NULL
        AND employment_type_effective_from_at_close IS NULL)
      OR (employment_type_id_at_close IS NOT NULL
        AND employment_type_assignment_id_at_close IS NOT NULL
        AND employment_type_effective_from_at_close IS NOT NULL)
    ),
  ADD CONSTRAINT attendance_period_holiday_snapshot_type_source_check
    CHECK (applicability_source<>'employment_type' OR
      employment_type_assignment_id_at_close IS NOT NULL);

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
  JOIN hr.attendance_period p
    ON p.company_id=ev.company_id AND p.id=ev.period_id
  JOIN hr.attendance_period_holiday_snapshot_set ss
    ON ss.company_id=ev.company_id AND ss.period_id=ev.period_id
      AND ss.close_event_id=ev.id AND ss.employee_id=NEW.employee_id
  WHERE ev.company_id=NEW.company_id AND ev.period_id=NEW.period_id
    AND ev.id=NEW.close_event_id;
  IF NOT FOUND OR close_event <> 'closed' OR snapshot_version <> 1
      OR close_actor <> NEW.created_by THEN
    RAISE EXCEPTION 'holiday snapshot close event mismatch' USING ERRCODE='23514';
  END IF;
  IF set_branch IS DISTINCT FROM NEW.branch_id_at_close THEN
    RAISE EXCEPTION 'holiday snapshot set branch mismatch' USING ERRCODE='23514';
  END IF;
  IF NOT NEW.holiday_id=ANY(expected_holiday_ids) THEN
    RAISE EXCEPTION 'holiday snapshot is outside its expected set' USING ERRCODE='23514';
  END IF;
  IF NEW.holiday_on < period_start OR NEW.holiday_on > period_end THEN
    RAISE EXCEPTION 'holiday snapshot date outside period' USING ERRCODE='23514';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM hr.employee e
    WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
      AND e.branch_id IS NOT DISTINCT FROM NEW.branch_id_at_close
  ) THEN
    RAISE EXCEPTION 'holiday snapshot employee scope mismatch' USING ERRCODE='23514';
  END IF;
  IF NEW.employment_type_assignment_id_at_close IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.employee_employment_type_assignment a
    WHERE a.company_id=NEW.company_id
      AND a.id=NEW.employment_type_assignment_id_at_close
      AND a.employee_id=NEW.employee_id
      AND a.employment_type_id=NEW.employment_type_id_at_close
      AND a.effective_from=NEW.employment_type_effective_from_at_close
      AND a.effective_from<=NEW.holiday_on
      AND NOT EXISTS (
        SELECT 1 FROM hr.employee_employment_type_assignment newer
        WHERE newer.company_id=a.company_id
          AND newer.employee_id=a.employee_id
          AND newer.effective_from<=NEW.holiday_on
          AND (newer.effective_from>a.effective_from OR
            (newer.effective_from=a.effective_from AND
              (newer.created_at>a.created_at OR
                (newer.created_at=a.created_at AND newer.id>a.id))))
      )
  ) THEN
    RAISE EXCEPTION 'holiday snapshot employment type mismatch' USING ERRCODE='23514';
  END IF;
  IF NEW.rule_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.attendance_holiday_applicability_rule r
    WHERE r.company_id=NEW.company_id AND r.id=NEW.rule_id
      AND r.holiday_id=NEW.holiday_id
      AND r.effective_from=NEW.rule_effective_from
      AND r.applicability=NEW.applicability
      AND ((NEW.applicability_source='employee'
          AND r.employee_id=NEW.employee_id AND r.branch_id IS NULL
          AND r.employment_type_id IS NULL)
        OR (NEW.applicability_source='branch'
          AND r.branch_id=NEW.branch_id_at_close AND r.employee_id IS NULL
          AND r.employment_type_id IS NULL)
        OR (NEW.applicability_source='employment_type'
          AND r.employment_type_id=NEW.employment_type_id_at_close
          AND r.branch_id IS NULL AND r.employee_id IS NULL))
  ) THEN
    RAISE EXCEPTION 'holiday snapshot rule scope mismatch' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_period_holiday_snapshot_guard() FROM PUBLIC;

-- Branch-scoped readers must not silently miss a company-wide employment-type
-- rule through RLS and then compute a branch-only result. This helper exposes
-- only a boolean conflict signal when an inaccessible type rule matches the
-- employee's immutable as-of assignment.
CREATE FUNCTION hr.attendance_employee_has_hidden_type_holiday_rule(
  p_company_id uuid,p_employee_id uuid,p_holiday_id uuid,p_holiday_on date
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_company_id IS NOT NULL AND p_employee_id IS NOT NULL
    AND p_holiday_id IS NOT NULL AND p_holiday_on IS NOT NULL
    AND NOT hr.can_access(p_company_id,'employee.read_sensitive')
    AND hr.attendance_employee_has_access(
      p_company_id,p_employee_id,'employee.read_sensitive')
    AND NOT EXISTS (
      SELECT 1 FROM hr.attendance_holiday_applicability_rule direct_rule
      WHERE direct_rule.company_id=p_company_id
        AND direct_rule.holiday_id=p_holiday_id
        AND direct_rule.employee_id=p_employee_id
        AND direct_rule.effective_from<=p_holiday_on
    )
    AND (
      EXISTS (
        SELECT 1
        FROM LATERAL (
          SELECT a.employment_type_id
          FROM hr.employee_employment_type_assignment a
          WHERE a.company_id=p_company_id AND a.employee_id=p_employee_id
            AND a.effective_from<=p_holiday_on
          ORDER BY a.effective_from DESC,a.created_at DESC,a.id DESC
          LIMIT 1
        ) assignment
        JOIN hr.attendance_holiday_applicability_rule r
          ON r.company_id=p_company_id
          AND r.holiday_id=p_holiday_id
          AND r.employment_type_id=assignment.employment_type_id
          AND r.effective_from<=p_holiday_on
      )
      OR (NOT EXISTS (
        SELECT 1 FROM hr.employee_employment_type_assignment a
        WHERE a.company_id=p_company_id AND a.employee_id=p_employee_id
          AND a.effective_from<=p_holiday_on
      ) AND EXISTS (
        SELECT 1 FROM hr.attendance_holiday_applicability_rule r
        WHERE r.company_id=p_company_id AND r.holiday_id=p_holiday_id
          AND r.employment_type_id IS NOT NULL
          AND r.effective_from<=p_holiday_on
      ))
    )
$$;
REVOKE ALL ON FUNCTION hr.attendance_employee_has_hidden_type_holiday_rule(
  uuid,uuid,uuid,date) FROM PUBLIC;
