-- F49/F42: pin the authenticated employee identity and current employee scope
-- for the caller's transaction. The lock order is employee -> app_user ->
-- identity binding, matching employee lifecycle (employee -> binding) and
-- account lifecycle (app_user -> binding) updates.
CREATE FUNCTION hr.lock_employee_identity_scope(p_company uuid)
RETURNS TABLE(employee_id uuid,branch_id uuid,employee_version integer)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  v_actor uuid;
  v_employee uuid;
  v_branch uuid;
  v_version integer;
  v_disabled_at timestamptz;
  v_binding uuid;
BEGIN
  v_actor:=hr.actor_id();
  IF p_company IS NULL OR v_actor IS NULL THEN RETURN; END IF;

  -- This first read discovers the row to lock. The active relationship is
  -- rechecked under a row lock after employee and account locks are held.
  SELECT b.employee_id INTO v_employee
  FROM hr.employee_identity_binding b
  WHERE b.company_id=p_company AND b.user_id=v_actor AND b.status='active';
  IF NOT FOUND THEN RETURN; END IF;

  SELECT e.branch_id,e.version INTO v_branch,v_version
  FROM hr.employee e
  WHERE e.company_id=p_company AND e.id=v_employee
    AND e.status='active' AND e.archived_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN RETURN; END IF;

  SELECT u.disabled_at INTO v_disabled_at
  FROM hr.app_user u WHERE u.id=v_actor FOR SHARE;
  IF NOT FOUND OR v_disabled_at IS NOT NULL THEN RETURN; END IF;

  SELECT b.id INTO v_binding
  FROM hr.employee_identity_binding b
  WHERE b.company_id=p_company AND b.employee_id=v_employee
    AND b.user_id=v_actor AND b.status='active'
  FOR SHARE;
  IF NOT FOUND THEN RETURN; END IF;

  RETURN QUERY SELECT v_employee,v_branch,v_version;
END
$$;
REVOKE ALL ON FUNCTION hr.lock_employee_identity_scope(uuid) FROM PUBLIC;

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.lock_employee_identity_scope(uuid) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.lock_employee_identity_scope(uuid) TO hr_dev_api';
  END IF;
END $$;
