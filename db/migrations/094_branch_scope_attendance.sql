-- Apply branch-scoped authorization to attendance rows without changing the
-- company-level role path. Branch context is derived from the referenced
-- employee/device records, never from a request-supplied branch value.

CREATE FUNCTION hr.attendance_branch_access(
  p_company_id uuid,p_branch_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_company_id IS NOT NULL AND p_permission IS NOT NULL
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND CASE
      WHEN hr.can_access(p_company_id,p_permission) THEN true
      WHEN p_branch_id IS NULL THEN false
      ELSE hr.can_access_branch(p_company_id,p_branch_id,p_permission)
        AND hr.can_access_branch(p_company_id,p_branch_id,'employee.read_sensitive')
        AND (hr.can_access_branch(p_company_id,p_branch_id,'employee.read')
          OR hr.can_access_branch(p_company_id,p_branch_id,'employee.manage'))
    END
$$;
REVOKE ALL ON FUNCTION hr.attendance_branch_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_branch_is_active(
  p_company_id uuid,p_branch_id uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_company_id IS NOT NULL AND p_branch_id IS NOT NULL
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND EXISTS (SELECT 1 FROM hr.branch b
      WHERE b.company_id=p_company_id AND b.id=p_branch_id AND b.archived_at IS NULL)
$$;
REVOKE ALL ON FUNCTION hr.attendance_branch_is_active(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.attendance_branch_write_access(
  p_company_id uuid,p_branch_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT CASE WHEN p_branch_id IS NULL
    THEN hr.attendance_branch_access(p_company_id,NULL,p_permission)
    ELSE EXISTS (SELECT 1 FROM hr.branch b WHERE b.company_id=p_company_id
      AND b.id=p_branch_id AND b.archived_at IS NULL)
      AND hr.attendance_branch_access(p_company_id,p_branch_id,p_permission)
  END
$$;
REVOKE ALL ON FUNCTION hr.attendance_branch_write_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_branch_read_access(
  p_company_id uuid,p_branch_id uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.app_user u
    WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND (
      (hr.can_access(p_company_id,'employee.read_sensitive')
        AND (hr.can_access(p_company_id,'employee.read')
          OR hr.can_access(p_company_id,'employee.manage')))
      OR (hr.can_access_branch(p_company_id,p_branch_id,'employee.read_sensitive')
        AND (hr.can_access_branch(p_company_id,p_branch_id,'employee.read')
          OR hr.can_access_branch(p_company_id,p_branch_id,'employee.manage')))
    )
$$;
REVOKE ALL ON FUNCTION hr.attendance_branch_read_access(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.attendance_employee_has_access(
  p_company_id uuid,p_employee_id uuid,p_permission text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE employee_branch uuid;
BEGIN
  IF p_company_id IS NULL OR p_employee_id IS NULL OR p_permission IS NULL
    OR NOT EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL) THEN RETURN false; END IF;
  SELECT e.branch_id INTO employee_branch FROM hr.employee e
    WHERE e.company_id=p_company_id AND e.id=p_employee_id;
  IF NOT FOUND THEN RETURN false; END IF;
  IF employee_branch IS NULL OR hr.can_access(p_company_id,p_permission) THEN
    RETURN hr.can_access(p_company_id,p_permission);
  END IF;
  RETURN hr.can_access_branch(p_company_id,employee_branch,p_permission)
    AND hr.can_access_branch(p_company_id,employee_branch,'employee.read_sensitive')
    AND (hr.can_access_branch(p_company_id,employee_branch,'employee.read')
      OR hr.can_access_branch(p_company_id,employee_branch,'employee.manage'));
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_employee_has_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_employee_write_access(
  p_company_id uuid,p_employee_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=p_company_id AND e.id=p_employee_id
      AND (e.branch_id IS NULL OR EXISTS (SELECT 1 FROM hr.branch b
        WHERE b.company_id=e.company_id AND b.id=e.branch_id AND b.archived_at IS NULL))
      AND hr.attendance_employee_has_access(p_company_id,p_employee_id,p_permission))
$$;
REVOKE ALL ON FUNCTION hr.attendance_employee_write_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_device_has_access(
  p_company_id uuid,p_device_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (
    SELECT 1 FROM hr.attendance_device d
    WHERE d.company_id=p_company_id AND d.id=p_device_id
      AND hr.attendance_branch_access(p_company_id,d.branch_id,p_permission)
  )
$$;
REVOKE ALL ON FUNCTION hr.attendance_device_has_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_device_write_access(
  p_company_id uuid,p_device_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.attendance_device d
    WHERE d.company_id=p_company_id AND d.id=p_device_id
      AND (d.branch_id IS NULL OR EXISTS (SELECT 1 FROM hr.branch b
        WHERE b.company_id=d.company_id AND b.id=d.branch_id AND b.archived_at IS NULL))
      AND hr.attendance_branch_write_access(p_company_id,d.branch_id,p_permission))
$$;
REVOKE ALL ON FUNCTION hr.attendance_device_write_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_punch_scope(
  p_company_id uuid,p_punch_id uuid
) RETURNS TABLE(
  employee_id uuid,employee_branch_id uuid,device_id uuid,device_branch_id uuid
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF p_company_id IS NULL OR p_punch_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM hr.app_user u WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL
  ) THEN RETURN; END IF;
  RETURN QUERY
  SELECT COALESCE(a.employee_id,p.employee_id),e.branch_id,p.device_id,d.branch_id
  FROM hr.attendance_punch p
  LEFT JOIN LATERAL (
    SELECT pa.employee_id FROM hr.attendance_punch_assignment pa
    WHERE pa.company_id=p.company_id AND pa.punch_id=p.id
    ORDER BY pa.created_at DESC,pa.id DESC LIMIT 1
  ) a ON true
  LEFT JOIN hr.employee e ON e.company_id=p.company_id
    AND e.id=COALESCE(a.employee_id,p.employee_id)
  LEFT JOIN hr.attendance_device d ON d.company_id=p.company_id AND d.id=p.device_id
  WHERE p.company_id=p_company_id AND p.id=p_punch_id;
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_punch_scope(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.attendance_punch_has_access(
  p_company_id uuid,p_punch_id uuid,p_permission text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  scoped record;
  has_branch boolean := false;
  found_punch boolean := false;
  company_only boolean := false;
BEGIN
  FOR scoped IN SELECT * FROM hr.attendance_punch_scope(p_company_id,p_punch_id) LOOP
    found_punch := true;
    IF scoped.employee_id IS NOT NULL AND scoped.employee_branch_id IS NULL THEN
      company_only := true;
    END IF;
    IF scoped.employee_branch_id IS NOT NULL THEN
      has_branch := true;
      IF NOT hr.attendance_branch_access(p_company_id,scoped.employee_branch_id,p_permission)
        THEN RETURN false; END IF;
    END IF;
    IF scoped.device_branch_id IS NOT NULL THEN
      has_branch := true;
      IF NOT hr.attendance_branch_access(p_company_id,scoped.device_branch_id,p_permission)
        THEN RETURN false; END IF;
    END IF;
  END LOOP;
  IF NOT found_punch THEN RETURN false; END IF;
  IF company_only THEN RETURN hr.can_access(p_company_id,p_permission); END IF;
  IF has_branch THEN RETURN true; END IF;
  RETURN hr.attendance_branch_access(p_company_id,NULL,p_permission);
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_punch_has_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_punch_write_access(
  p_company_id uuid,p_punch_id uuid,p_permission text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  scoped record;
  has_branch boolean := false;
  found_punch boolean := false;
  company_only boolean := false;
  employee_branch uuid;
  device_branch uuid;
BEGIN
  FOR scoped IN SELECT * FROM hr.attendance_punch_scope(p_company_id,p_punch_id) LOOP
    found_punch := true;
    IF scoped.employee_id IS NOT NULL AND scoped.employee_branch_id IS NULL THEN
      company_only := true;
    END IF;
    IF scoped.employee_branch_id IS NOT NULL THEN
      has_branch := true;
      employee_branch := scoped.employee_branch_id;
      IF NOT hr.attendance_branch_write_access(p_company_id,scoped.employee_branch_id,p_permission)
        THEN RETURN false; END IF;
    END IF;
    IF scoped.device_branch_id IS NOT NULL THEN
      has_branch := true;
      device_branch := scoped.device_branch_id;
      IF NOT hr.attendance_branch_write_access(p_company_id,scoped.device_branch_id,p_permission)
        THEN RETURN false; END IF;
    END IF;
  END LOOP;
  IF NOT found_punch THEN RETURN false; END IF;
  IF employee_branch IS NOT NULL AND device_branch IS NOT NULL
    AND employee_branch<>device_branch
    AND NOT (hr.can_access(p_company_id,'employee.manage')
      AND hr.can_access(p_company_id,'employee.read_sensitive')) THEN RETURN false; END IF;
  IF company_only THEN RETURN hr.can_access(p_company_id,p_permission); END IF;
  IF has_branch THEN RETURN true; END IF;
  RETURN hr.attendance_branch_write_access(p_company_id,NULL,p_permission);
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_punch_write_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_punch_assignment_access(
  p_company_id uuid,p_punch_id uuid,p_employee_id uuid,p_permission text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  scoped record;
  target_branch uuid;
  company_allowed boolean;
BEGIN
  SELECT e.branch_id INTO target_branch FROM hr.employee e
    WHERE e.company_id=p_company_id AND e.id=p_employee_id;
  IF NOT FOUND THEN RETURN false; END IF;
  SELECT hr.can_access(p_company_id,p_permission) INTO company_allowed;
  FOR scoped IN SELECT * FROM hr.attendance_punch_scope(p_company_id,p_punch_id) LOOP
    IF scoped.employee_id IS NOT NULL OR scoped.employee_branch_id IS NOT NULL THEN
      RETURN false;
    END IF;
    IF scoped.device_branch_id IS NULL OR target_branch IS NULL THEN
      RETURN company_allowed;
    END IF;
    IF scoped.device_branch_id<>target_branch AND NOT company_allowed THEN RETURN false; END IF;
    RETURN hr.attendance_branch_write_access(p_company_id,scoped.device_branch_id,p_permission)
      AND hr.attendance_branch_write_access(p_company_id,target_branch,p_permission);
  END LOOP;
  RETURN false;
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_punch_assignment_access(uuid,uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_punch_source_access(
  p_company_id uuid,p_employee_id uuid,p_device_id uuid,p_permission text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  employee_branch uuid;
  device_branch uuid;
  has_branch boolean := false;
  company_only boolean := false;
BEGIN
  IF p_company_id IS NULL OR p_permission IS NULL OR NOT EXISTS (
    SELECT 1 FROM hr.app_user u WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL
  ) THEN RETURN false; END IF;
  IF p_employee_id IS NOT NULL THEN
    SELECT e.branch_id INTO employee_branch FROM hr.employee e
      WHERE e.company_id=p_company_id AND e.id=p_employee_id;
    IF NOT FOUND THEN RETURN false; END IF;
    IF employee_branch IS NOT NULL THEN
      has_branch := true;
    ELSE
      company_only := true;
    END IF;
    IF employee_branch IS NOT NULL AND
      NOT hr.attendance_branch_write_access(p_company_id,employee_branch,p_permission)
      THEN RETURN false; END IF;
  END IF;
  IF p_device_id IS NOT NULL THEN
    SELECT d.branch_id INTO device_branch FROM hr.attendance_device d
      WHERE d.company_id=p_company_id AND d.id=p_device_id;
    IF NOT FOUND THEN RETURN false; END IF;
    IF device_branch IS NOT NULL THEN
      has_branch := true;
    ELSE
      company_only := true;
    END IF;
  END IF;
  IF device_branch IS NOT NULL AND
    NOT hr.attendance_branch_write_access(p_company_id,device_branch,p_permission)
    THEN RETURN false; END IF;
  IF employee_branch IS NOT NULL AND device_branch IS NOT NULL
    AND employee_branch<>device_branch
    AND NOT (hr.can_access(p_company_id,'employee.manage')
      AND hr.can_access(p_company_id,'employee.read_sensitive')) THEN RETURN false; END IF;
  IF company_only THEN RETURN hr.can_access(p_company_id,p_permission); END IF;
  IF has_branch THEN RETURN true; END IF;
  RETURN hr.can_access(p_company_id,p_permission);
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_punch_source_access(uuid,uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_device_employee_access(
  p_company_id uuid,p_device_id uuid,p_employee_id uuid,p_permission text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  device_branch uuid;
  employee_branch uuid;
  company_allowed boolean;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM hr.app_user u
    WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL) THEN RETURN false; END IF;
  SELECT d.branch_id INTO device_branch FROM hr.attendance_device d
    WHERE d.company_id=p_company_id AND d.id=p_device_id;
  IF NOT FOUND THEN RETURN false; END IF;
  SELECT e.branch_id INTO employee_branch FROM hr.employee e
    WHERE e.company_id=p_company_id AND e.id=p_employee_id;
  IF NOT FOUND THEN RETURN false; END IF;
  SELECT hr.can_access(p_company_id,p_permission) INTO company_allowed;
  IF device_branch IS NOT NULL AND employee_branch IS NOT NULL
      AND device_branch<>employee_branch AND NOT company_allowed THEN RETURN false; END IF;
  RETURN hr.attendance_branch_access(p_company_id,device_branch,p_permission)
    AND hr.attendance_branch_access(p_company_id,employee_branch,p_permission);
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_device_employee_access(uuid,uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_device_employee_write_access(
  p_company_id uuid,p_device_id uuid,p_employee_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.attendance_device d
    JOIN hr.employee e ON e.company_id=d.company_id
    WHERE d.company_id=p_company_id AND d.id=p_device_id AND e.id=p_employee_id
      AND e.status='active' AND e.archived_at IS NULL
      AND (d.branch_id IS NULL OR EXISTS (SELECT 1 FROM hr.branch b
        WHERE b.company_id=d.company_id AND b.id=d.branch_id AND b.archived_at IS NULL))
      AND (e.branch_id IS NULL OR EXISTS (SELECT 1 FROM hr.branch b
        WHERE b.company_id=e.company_id AND b.id=e.branch_id AND b.archived_at IS NULL))
      AND hr.attendance_device_employee_access(p_company_id,p_device_id,p_employee_id,p_permission))
$$;
REVOKE ALL ON FUNCTION hr.attendance_device_employee_write_access(uuid,uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.attendance_device_mapping_target(
  p_company_id uuid,p_device_id uuid,p_fingerprint bytea
) RETURNS TABLE(mapped boolean,employee_id uuid,employee_branch_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT true,
    CASE WHEN hr.attendance_employee_has_access(
      p_company_id,m.employee_id,'employee.read_sensitive') THEN m.employee_id END,
    CASE WHEN hr.attendance_employee_has_access(
      p_company_id,m.employee_id,'employee.read_sensitive') THEN e.branch_id END
  FROM hr.attendance_device d
  JOIN LATERAL (
    SELECT mapping.employee_id FROM hr.attendance_device_employee_mapping mapping
    WHERE mapping.company_id=d.company_id AND mapping.device_id=d.id
      AND mapping.external_user_fingerprint=p_fingerprint
    ORDER BY mapping.created_at DESC,mapping.id DESC LIMIT 1
  ) m ON true
  JOIN hr.employee e ON e.company_id=d.company_id AND e.id=m.employee_id
  WHERE d.company_id=p_company_id AND d.id=p_device_id AND d.archived_at IS NULL
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND hr.attendance_branch_access(p_company_id,d.branch_id,'employee.read_sensitive')
$$;
REVOKE ALL ON FUNCTION hr.attendance_device_mapping_target(uuid,uuid,bytea) FROM PUBLIC;

CREATE FUNCTION hr.attendance_report_config_access(p_company_id uuid)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  branch_text text;
  report_branch uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM hr.app_user u
    WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL) THEN RETURN false; END IF;
  IF hr.can_access(p_company_id,'employee.read_sensitive') THEN RETURN true; END IF;
  branch_text := current_setting('hr.attendance_branch_id',true);
  IF branch_text IS NULL OR branch_text !~* '^[a-f0-9-]{36}$' THEN RETURN false; END IF;
  report_branch := branch_text::uuid;
  RETURN hr.attendance_branch_read_access(p_company_id,report_branch);
EXCEPTION WHEN invalid_text_representation THEN
  RETURN false;
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_report_config_access(uuid) FROM PUBLIC;

CREATE FUNCTION hr.attendance_period_is_open(
  p_company_id uuid,p_branch_ids uuid[],p_occurs_at timestamptz
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE allowed boolean;
BEGIN
  IF p_company_id IS NULL OR p_occurs_at IS NULL OR NOT EXISTS (
    SELECT 1 FROM hr.app_user u WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL
  ) THEN RETURN false; END IF;
  IF p_branch_ids IS NULL THEN
    allowed := hr.can_access(p_company_id,'employee.manage')
      AND hr.can_access(p_company_id,'employee.read_sensitive');
  ELSE
    IF cardinality(p_branch_ids)=0 OR p_branch_ids<>ARRAY(
      SELECT DISTINCT scoped.branch_id FROM unnest(p_branch_ids) scoped(branch_id)
      ORDER BY scoped.branch_id
    ) THEN RETURN false; END IF;
    SELECT COALESCE(bool_and(
      hr.attendance_branch_write_access(p_company_id,branch_id,'employee.manage')
      AND hr.attendance_branch_write_access(p_company_id,branch_id,'employee.read_sensitive')
    ),false) INTO allowed FROM unnest(p_branch_ids) scope(branch_id);
  END IF;
  IF NOT allowed THEN RETURN false; END IF;
  RETURN NOT EXISTS (
    SELECT 1 FROM hr.attendance_period p
    JOIN LATERAL (
      SELECT event FROM hr.attendance_period_event e
      WHERE e.company_id=p.company_id AND e.period_id=p.id
      ORDER BY e.sequence DESC LIMIT 1
    ) latest ON true
    WHERE p.company_id=p_company_id
      AND p.starts_on <= (p_occurs_at AT TIME ZONE 'Asia/Beirut')::date
      AND p.ends_on >= (p_occurs_at AT TIME ZONE 'Asia/Beirut')::date
      AND latest.event='closed'
  );
END
$$;
REVOKE ALL ON FUNCTION hr.attendance_period_is_open(uuid,uuid[],timestamptz) FROM PUBLIC;

-- Devices, logs and mappings follow their actual device/employee scope.
ALTER POLICY branch_read ON hr.branch USING (
  hr.can_access_branch(company_id,id,'branch.read')
  OR hr.can_access_branch(company_id,id,'branch.manage')
  OR (hr.can_access_branch(company_id,id,'employee.read_sensitive')
    AND (hr.can_access_branch(company_id,id,'employee.read')
      OR hr.can_access_branch(company_id,id,'employee.manage'))));

ALTER POLICY attendance_device_read ON hr.attendance_device USING (
  hr.attendance_branch_access(company_id,branch_id,'employee.read_sensitive'));
ALTER POLICY attendance_device_insert ON hr.attendance_device WITH CHECK (
  created_by=hr.actor_id()
  AND hr.attendance_branch_write_access(company_id,branch_id,'employee.manage')
  AND hr.attendance_branch_write_access(company_id,branch_id,'employee.read_sensitive'));
ALTER POLICY attendance_device_update ON hr.attendance_device
  USING (hr.attendance_branch_write_access(company_id,branch_id,'employee.manage')
    AND hr.attendance_branch_write_access(company_id,branch_id,'employee.read_sensitive'))
  WITH CHECK (hr.attendance_branch_write_access(company_id,branch_id,'employee.manage')
    AND hr.attendance_branch_write_access(company_id,branch_id,'employee.read_sensitive'));

ALTER POLICY attendance_device_log_read ON hr.attendance_device_log USING (
  hr.attendance_device_has_access(company_id,device_id,'employee.read_sensitive'));
ALTER POLICY attendance_device_log_insert ON hr.attendance_device_log WITH CHECK (
  actor_id IS NOT DISTINCT FROM hr.actor_id()
  AND hr.attendance_device_write_access(company_id,device_id,'employee.manage')
  AND hr.attendance_device_write_access(company_id,device_id,'employee.read_sensitive'));

ALTER POLICY attendance_device_employee_mapping_read
  ON hr.attendance_device_employee_mapping USING (
    hr.attendance_device_employee_access(company_id,device_id,employee_id,'employee.read_sensitive'));
ALTER POLICY attendance_device_employee_mapping_insert
  ON hr.attendance_device_employee_mapping WITH CHECK (
    mapped_by=hr.actor_id()
    AND hr.attendance_device_employee_write_access(company_id,device_id,employee_id,'employee.manage')
    AND hr.attendance_device_employee_write_access(company_id,device_id,employee_id,'employee.read_sensitive'));

-- Punch visibility requires all non-null employee and device branches. A row
-- with neither source context is company-only.
ALTER POLICY attendance_punch_read ON hr.attendance_punch USING (
  hr.attendance_punch_has_access(company_id,id,'employee.read_sensitive'));
ALTER POLICY attendance_punch_insert ON hr.attendance_punch WITH CHECK (
  created_by=hr.actor_id()
  AND hr.attendance_punch_source_access(company_id,employee_id,device_id,'employee.manage')
  AND hr.attendance_punch_source_access(company_id,employee_id,device_id,'employee.read_sensitive'));

ALTER POLICY attendance_punch_assignment_read ON hr.attendance_punch_assignment USING (
  hr.attendance_punch_has_access(company_id,punch_id,'employee.read_sensitive')
  AND hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY attendance_punch_assignment_insert ON hr.attendance_punch_assignment WITH CHECK (
  assigned_by=hr.actor_id()
  AND hr.attendance_punch_assignment_access(company_id,punch_id,employee_id,'employee.manage')
  AND hr.attendance_punch_assignment_access(company_id,punch_id,employee_id,'employee.read_sensitive')
  AND hr.attendance_employee_write_access(company_id,employee_id,'employee.manage')
  AND hr.attendance_employee_write_access(company_id,employee_id,'employee.read_sensitive'));

ALTER POLICY attendance_correction_read ON hr.attendance_correction USING (
  hr.attendance_punch_has_access(company_id,punch_id,'employee.read_sensitive'));
ALTER POLICY attendance_correction_insert ON hr.attendance_correction WITH CHECK (
  requested_by=hr.actor_id()
  AND hr.attendance_punch_write_access(company_id,punch_id,'employee.manage')
  AND hr.attendance_punch_write_access(company_id,punch_id,'employee.read_sensitive'));
ALTER POLICY attendance_correction_decision_read ON hr.attendance_correction_decision USING (
  EXISTS (SELECT 1 FROM hr.attendance_correction c
    WHERE c.company_id=attendance_correction_decision.company_id
      AND c.id=attendance_correction_decision.correction_id));
ALTER POLICY attendance_correction_decision_insert ON hr.attendance_correction_decision WITH CHECK (
  decided_by=hr.actor_id()
  AND EXISTS (SELECT 1 FROM hr.attendance_correction c
    WHERE c.company_id=attendance_correction_decision.company_id
      AND c.id=attendance_correction_decision.correction_id
      AND hr.attendance_punch_write_access(c.company_id,c.punch_id,'employee.manage')
      AND hr.attendance_punch_write_access(c.company_id,c.punch_id,'employee.read_sensitive')
      AND c.requested_by<>hr.actor_id()));

ALTER POLICY attendance_overtime_request_read ON hr.attendance_overtime_request USING (
  hr.attendance_employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY attendance_overtime_request_insert ON hr.attendance_overtime_request WITH CHECK (
  requested_by=hr.actor_id()
  AND hr.attendance_employee_write_access(company_id,employee_id,'employee.manage')
  AND hr.attendance_employee_write_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY attendance_overtime_decision_read ON hr.attendance_overtime_decision USING (
  EXISTS (SELECT 1 FROM hr.attendance_overtime_request r
    WHERE r.company_id=attendance_overtime_decision.company_id
      AND r.id=attendance_overtime_decision.request_id));
ALTER POLICY attendance_overtime_decision_insert ON hr.attendance_overtime_decision WITH CHECK (
  decided_by=hr.actor_id()
  AND EXISTS (SELECT 1 FROM hr.attendance_overtime_request r
    WHERE r.company_id=attendance_overtime_decision.company_id
      AND r.id=attendance_overtime_decision.request_id
      AND hr.attendance_employee_write_access(r.company_id,r.employee_id,'employee.manage')
      AND hr.attendance_employee_write_access(r.company_id,r.employee_id,'employee.read_sensitive')
      AND r.requested_by<>hr.actor_id()));

-- Configuration tables are company-only except the read-only inputs used
-- inside a validated employee attendance report transaction.
ALTER POLICY attendance_company_holiday_read ON hr.attendance_company_holiday
  USING (hr.attendance_report_config_access(company_id));
ALTER POLICY attendance_night_window_read ON hr.attendance_night_window
  USING (hr.attendance_report_config_access(company_id));
ALTER POLICY attendance_holiday_applicability_review_read
  ON hr.attendance_holiday_applicability_review
  USING (hr.attendance_report_config_access(company_id));
