-- F43 read-only subject discovery for users with exact travel.read and
-- employee.read_sensitive scope. Stored-scope requests remain discoverable
-- after an employee moves branches, but only under migration 123's read rule.
CREATE FUNCTION hr.travel_read_subjects(p_company uuid)
RETURNS TABLE(employee_id uuid, employee_no text)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT DISTINCT e.id,e.employee_no
  FROM hr.employee e
  WHERE e.company_id=p_company AND e.status='active' AND e.archived_at IS NULL
    AND (
      (hr.employee_has_access(e.company_id,e.id,'employee.read_sensitive')
        AND hr.travel_scope_access(e.company_id,e.branch_id,'travel.read'))
      OR EXISTS (
        SELECT 1 FROM hr.travel_request r
        WHERE r.company_id=e.company_id AND r.employee_id=e.id
          AND hr.travel_scope_access(r.company_id,r.branch_id,'travel.read')
          AND CASE WHEN r.branch_id IS NULL
            THEN hr.can_access(r.company_id,'employee.read_sensitive')
            ELSE hr.can_access_branch(r.company_id,r.branch_id,
              'employee.read_sensitive')
          END
      )
    )
  ORDER BY e.employee_no,e.id
$$;
REVOKE ALL ON FUNCTION hr.travel_read_subjects(uuid) FROM PUBLIC;

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.travel_read_subjects(uuid) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.travel_read_subjects(uuid) TO hr_dev_api';
  END IF;
END $$;
