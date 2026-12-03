DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_l07_authz') THEN
    CREATE ROLE hrpro_l07_authz NOLOGIN BYPASSRLS NOCREATEDB NOCREATEROLE NOINHERIT;
  END IF;
END
$$;

ALTER ROLE hrpro_l07_authz NOLOGIN BYPASSRLS NOCREATEDB NOCREATEROLE NOINHERIT;

CREATE FUNCTION hr.l07_lock_authz_scope(
  p_company_id uuid,p_actor_ids uuid[],p_mode text
) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,hr AS $$
DECLARE
  actor_id uuid;
BEGIN
  IF p_mode IS NULL OR p_mode NOT IN ('shared','exclusive') OR p_actor_ids IS NULL
    OR cardinality(p_actor_ids)=0 OR array_position(p_actor_ids,NULL) IS NOT NULL
    OR (p_company_id IS NULL AND cardinality(p_actor_ids)=0) THEN
    RAISE EXCEPTION 'invalid authorization gate request' USING ERRCODE='22023';
  END IF;
  IF p_company_id IS NOT NULL THEN
    IF p_mode='shared' THEN
      PERFORM pg_catalog.pg_advisory_xact_lock_shared(
        pg_catalog.hashtextextended('hr:l07:company:'||p_company_id::text,0));
    ELSE
      PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('hr:l07:company:'||p_company_id::text,0));
    END IF;
  END IF;
  FOR actor_id IN
    SELECT DISTINCT scoped.id FROM unnest(p_actor_ids) AS scoped(id) ORDER BY scoped.id
  LOOP
    IF p_mode='shared' THEN
      PERFORM pg_catalog.pg_advisory_xact_lock_shared(
        pg_catalog.hashtextextended('hr:l07:actor:'||actor_id::text,0));
    ELSE
      PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('hr:l07:actor:'||actor_id::text,0));
    END IF;
  END LOOP;
END
$$;
REVOKE ALL ON FUNCTION hr.l07_lock_authz_scope(uuid,uuid[],text) FROM PUBLIC;

CREATE FUNCTION hr.l07_preflight_employee_batch(
  p_company_id uuid,
  p_actor_id uuid,
  p_session_digest bytea,
  p_mode text,
  p_target_employee_ids uuid[],
  p_destination_branch_ids uuid[],
  p_destination_unit_ids uuid[]
) RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  row_count integer;
  target_count integer;
  source_branches uuid[];
  unit_branches uuid[];
  relevant_branches uuid[];
  relevant_units uuid[];
  locked_count integer;
  row_index integer;
  employee_row record;
  unit_branch uuid;
  unit_archived timestamptz;
  employee_permission text;
BEGIN
  row_count := COALESCE(cardinality(p_destination_branch_ids),0);
  IF p_company_id IS NULL OR p_actor_id IS NULL OR p_actor_id IS DISTINCT FROM hr.actor_id()
    OR p_session_digest IS NULL OR octet_length(p_session_digest)<>32
    OR p_mode IS NULL OR p_mode NOT IN ('create','update') OR row_count NOT BETWEEN 1 AND 500
    OR COALESCE(cardinality(p_destination_unit_ids),0)<>row_count
    OR COALESCE(cardinality(p_target_employee_ids),0)<>row_count THEN
    RETURN false;
  END IF;
  IF p_mode='create' THEN
    IF EXISTS (SELECT 1 FROM unnest(p_target_employee_ids) AS target(id) WHERE id IS NOT NULL) THEN
      RETURN false;
    END IF;
  ELSE
    IF EXISTS (SELECT 1 FROM unnest(p_target_employee_ids) AS target(id) WHERE id IS NULL)
      OR (SELECT count(DISTINCT target.id) FROM unnest(p_target_employee_ids) AS target(id))<>row_count THEN
      RETURN false;
    END IF;
  END IF;

  PERFORM hr.l07_lock_authz_scope(p_company_id,ARRAY[p_actor_id],'shared');

  PERFORM 1 FROM hr.session s
  WHERE s.token_digest=p_session_digest AND s.user_id=p_actor_id
    AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp()
  FOR SHARE;
  IF NOT FOUND THEN RETURN false; END IF;

  PERFORM 1 FROM hr.app_user u
  WHERE u.id=p_actor_id AND u.disabled_at IS NULL
  FOR SHARE;
  IF NOT FOUND THEN RETURN false; END IF;

  PERFORM 1 FROM hr.company c
  WHERE c.id=p_company_id AND c.archived_at IS NULL
  FOR SHARE;
  IF NOT FOUND THEN RETURN false; END IF;

  PERFORM 1 FROM hr.membership m
  WHERE m.company_id=p_company_id AND m.user_id=p_actor_id
  FOR SHARE;
  IF NOT FOUND THEN RETURN false; END IF;

  source_branches := array_fill(NULL::uuid,ARRAY[row_count]);
  target_count := 0;
  IF p_mode='update' THEN
    FOR employee_row IN
      SELECT e.id,e.branch_id
      FROM hr.employee e
      WHERE e.company_id=p_company_id AND e.id=ANY(p_target_employee_ids)
      ORDER BY e.id
      FOR UPDATE OF e
    LOOP
      target_count := target_count+1;
      row_index := array_position(p_target_employee_ids,employee_row.id);
      source_branches[row_index] := employee_row.branch_id;
    END LOOP;
    IF target_count<>row_count THEN RETURN false; END IF;
  END IF;

  -- Discover each destination unit's branch while the company authorization
  -- gate is held. These are positional, like the request arrays, so each
  -- employee row is checked against the branch that actually owns its unit.
  unit_branches := array_fill(NULL::uuid,ARRAY[row_count]);
  FOR row_index IN 1..row_count LOOP
    IF p_destination_unit_ids[row_index] IS NOT NULL THEN
      SELECT ou.branch_id,ou.archived_at INTO unit_branch,unit_archived
      FROM hr.organization_unit ou
      WHERE ou.company_id=p_company_id AND ou.id=p_destination_unit_ids[row_index];
      IF NOT FOUND OR unit_archived IS NOT NULL THEN RETURN false; END IF;
      unit_branches[row_index] := unit_branch;
    END IF;
  END LOOP;

  SELECT COALESCE(array_agg(branch_id ORDER BY branch_id),ARRAY[]::uuid[])
  INTO relevant_branches
  FROM (
    SELECT DISTINCT scoped.branch_id
    FROM unnest(source_branches||p_destination_branch_ids||unit_branches) AS scoped(branch_id)
    WHERE scoped.branch_id IS NOT NULL
  ) AS branches;
  PERFORM 1 FROM hr.branch b
  WHERE b.company_id=p_company_id AND b.id=ANY(relevant_branches)
  ORDER BY b.id
  FOR SHARE;
  SELECT count(*) INTO locked_count FROM hr.branch b
  WHERE b.company_id=p_company_id AND b.id=ANY(relevant_branches)
    AND b.archived_at IS NULL;
  IF locked_count<>COALESCE(cardinality(relevant_branches),0) THEN RETURN false; END IF;

  SELECT COALESCE(array_agg(unit_id ORDER BY unit_id),ARRAY[]::uuid[])
  INTO relevant_units
  FROM (
    SELECT DISTINCT scoped.unit_id
    FROM unnest(p_destination_unit_ids) AS scoped(unit_id)
    WHERE scoped.unit_id IS NOT NULL
  ) AS units;
  PERFORM 1 FROM hr.organization_unit ou
  WHERE ou.company_id=p_company_id AND ou.id=ANY(relevant_units)
  ORDER BY ou.id
  FOR SHARE;
  SELECT count(*) INTO locked_count FROM hr.organization_unit ou
  WHERE ou.company_id=p_company_id AND ou.id=ANY(relevant_units)
    AND ou.archived_at IS NULL;
  IF locked_count<>COALESCE(cardinality(relevant_units),0) THEN RETURN false; END IF;

  PERFORM 1 FROM hr.permission_grant g
  WHERE g.company_id=p_company_id AND g.user_id=p_actor_id
  ORDER BY g.company_id,g.user_id,g.permission
  FOR SHARE;
  PERFORM 1 FROM hr.user_company_role u
  WHERE u.company_id=p_company_id AND u.user_id=p_actor_id
  ORDER BY u.company_id,u.user_id,u.role_code
  FOR SHARE;
  PERFORM 1 FROM hr.user_branch_role u
  WHERE u.company_id=p_company_id AND u.user_id=p_actor_id
    AND u.branch_id=ANY(relevant_branches)
  ORDER BY u.company_id,u.branch_id,u.user_id,u.role_code
  FOR SHARE;
  PERFORM 1 FROM hr.company_role r
  WHERE r.company_id=p_company_id AND (
    EXISTS (SELECT 1 FROM hr.user_company_role u
      WHERE u.company_id=r.company_id AND u.user_id=p_actor_id AND u.role_code=r.role_code)
    OR EXISTS (SELECT 1 FROM hr.user_branch_role u
      WHERE u.company_id=r.company_id AND u.user_id=p_actor_id
        AND u.branch_id=ANY(relevant_branches) AND u.role_code=r.role_code))
  ORDER BY r.company_id,r.role_code
  FOR SHARE;
  PERFORM 1 FROM hr.role_permission rp
  WHERE rp.company_id=p_company_id AND (
    EXISTS (SELECT 1 FROM hr.user_company_role u
      WHERE u.company_id=rp.company_id AND u.user_id=p_actor_id AND u.role_code=rp.role_code)
    OR EXISTS (SELECT 1 FROM hr.user_branch_role u
      WHERE u.company_id=rp.company_id AND u.user_id=p_actor_id
        AND u.branch_id=ANY(relevant_branches) AND u.role_code=rp.role_code))
  ORDER BY rp.company_id,rp.role_code,rp.permission
  FOR SHARE;

  FOR row_index IN 1..row_count LOOP
    FOREACH employee_permission IN ARRAY ARRAY['employee.manage','employee.read_sensitive'] LOOP
      IF source_branches[row_index] IS NULL THEN
        IF NOT hr.can_access(p_company_id,employee_permission) THEN RETURN false; END IF;
      ELSIF NOT hr.can_access_branch(p_company_id,source_branches[row_index],employee_permission) THEN
        RETURN false;
      END IF;
      IF p_destination_branch_ids[row_index] IS NULL THEN
        IF NOT hr.can_access(p_company_id,employee_permission) THEN RETURN false; END IF;
      ELSIF NOT hr.can_access_branch(p_company_id,p_destination_branch_ids[row_index],employee_permission) THEN
        RETURN false;
      END IF;
      IF unit_branches[row_index] IS NOT NULL
        AND NOT hr.can_access_branch(p_company_id,unit_branches[row_index],employee_permission) THEN
        RETURN false;
      END IF;
    END LOOP;

    IF p_destination_unit_ids[row_index] IS NOT NULL THEN
      SELECT ou.branch_id,ou.archived_at INTO unit_branch,unit_archived
      FROM hr.organization_unit ou
      WHERE ou.company_id=p_company_id AND ou.id=p_destination_unit_ids[row_index]
      FOR SHARE;
      IF NOT FOUND OR unit_archived IS NOT NULL
        OR unit_branch IS DISTINCT FROM unit_branches[row_index] THEN
        RETURN false;
      END IF;
    END IF;
  END LOOP;
  RETURN true;
END
$$;

GRANT SELECT (token_digest,user_id,expires_at,revoked_at) ON hr.session TO hrpro_l07_authz;
GRANT UPDATE (revoked_at) ON hr.session TO hrpro_l07_authz;
GRANT SELECT (id,disabled_at) ON hr.app_user TO hrpro_l07_authz;
GRANT UPDATE (disabled_at) ON hr.app_user TO hrpro_l07_authz;
GRANT SELECT (id,archived_at) ON hr.company TO hrpro_l07_authz;
GRANT UPDATE (archived_at) ON hr.company TO hrpro_l07_authz;
GRANT SELECT (company_id,user_id,role_version) ON hr.membership TO hrpro_l07_authz;
GRANT UPDATE (role_version) ON hr.membership TO hrpro_l07_authz;
GRANT SELECT (company_id,user_id,permission) ON hr.permission_grant TO hrpro_l07_authz;
GRANT UPDATE (permission) ON hr.permission_grant TO hrpro_l07_authz;
GRANT SELECT (company_id,user_id,role_code) ON hr.user_company_role TO hrpro_l07_authz;
GRANT UPDATE (role_code) ON hr.user_company_role TO hrpro_l07_authz;
GRANT SELECT (company_id,branch_id,user_id,role_code) ON hr.user_branch_role TO hrpro_l07_authz;
GRANT UPDATE (role_code) ON hr.user_branch_role TO hrpro_l07_authz;
GRANT SELECT (company_id,role_code) ON hr.company_role TO hrpro_l07_authz;
GRANT UPDATE (role_code) ON hr.company_role TO hrpro_l07_authz;
GRANT SELECT (company_id,role_code,permission) ON hr.role_permission TO hrpro_l07_authz;
GRANT UPDATE (permission) ON hr.role_permission TO hrpro_l07_authz;
GRANT SELECT (id,company_id,archived_at) ON hr.branch TO hrpro_l07_authz;
GRANT UPDATE (archived_at) ON hr.branch TO hrpro_l07_authz;
GRANT SELECT (id,company_id,branch_id,archived_at) ON hr.organization_unit TO hrpro_l07_authz;
GRANT UPDATE (archived_at) ON hr.organization_unit TO hrpro_l07_authz;
GRANT SELECT (id,company_id,branch_id,version,archived_at) ON hr.employee TO hrpro_l07_authz;
GRANT UPDATE (branch_id,version) ON hr.employee TO hrpro_l07_authz;
GRANT USAGE ON SCHEMA hr TO hrpro_l07_authz;
GRANT EXECUTE ON FUNCTION hr.actor_id(),hr.can_access(uuid,text),
  hr.can_access_branch(uuid,uuid,text),hr.l07_lock_authz_scope(uuid,uuid[],text)
  TO hrpro_l07_authz;

GRANT CREATE ON SCHEMA hr TO hrpro_l07_authz;
ALTER FUNCTION hr.l07_preflight_employee_batch(uuid,uuid,bytea,text,uuid[],uuid[],uuid[])
  OWNER TO hrpro_l07_authz;
REVOKE CREATE ON SCHEMA hr FROM hrpro_l07_authz;
REVOKE ALL ON FUNCTION hr.l07_preflight_employee_batch(uuid,uuid,bytea,text,uuid[],uuid[],uuid[])
  FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.l07_lock_authz_scope(uuid,uuid[],text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.write_company(
  p_action text,p_id uuid,p_version integer,p_operation uuid,p_fields jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  actor uuid := hr.actor_id();
  signature bytea := sha256(convert_to(
    jsonb_build_array(p_action,p_id,p_version,p_fields)::text,'UTF8'));
  cached hr.company_write_receipt;
  prior hr.company;
  changed hr.company;
  result jsonb;
BEGIN
  IF actor IS NULL THEN
    RAISE EXCEPTION 'permission denied' USING ERRCODE='42501';
  END IF;
  IF p_action='create' THEN
    PERFORM hr.l07_lock_authz_scope(NULL,ARRAY[actor],'exclusive');
  ELSE
    PERFORM hr.l07_lock_authz_scope(p_id,ARRAY[actor],'exclusive');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM hr.app_user WHERE id=actor AND disabled_at IS NULL) THEN
    RAISE EXCEPTION 'permission denied' USING ERRCODE='42501';
  END IF;
  IF p_action IS NULL OR p_action NOT IN ('create','edit','archive') OR p_operation IS NULL
    OR ((p_action='create') IS DISTINCT FROM (p_id IS NULL AND p_version IS NULL))
    OR (p_action<>'create' AND (p_id IS NULL OR p_version IS NULL OR p_version < 1)) THEN
    RAISE EXCEPTION 'invalid operation' USING ERRCODE='22023';
  END IF;
  IF p_action='create' THEN
    IF NOT EXISTS(SELECT 1 FROM hr.company_creator WHERE user_id=actor) THEN
      RAISE EXCEPTION 'permission denied' USING ERRCODE='42501';
    END IF;
  ELSIF NOT hr.assigned_permission(p_id,'company.manage') THEN
    RAISE EXCEPTION 'permission denied' USING ERRCODE='42501';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(actor::text || p_operation::text,0));
  SELECT * INTO cached FROM hr.company_write_receipt WHERE user_id=actor AND operation_id=p_operation;
  IF FOUND THEN
    IF cached.digest <> signature THEN
      RAISE EXCEPTION 'operation conflict' USING ERRCODE='P0409';
    END IF;
    RETURN cached.result;
  END IF;
  IF p_action<>'create' THEN
    SELECT * INTO prior FROM hr.company WHERE id=p_id FOR UPDATE;
    IF NOT FOUND OR prior.version<>p_version OR prior.archived_at IS NOT NULL THEN
      RAISE EXCEPTION 'version conflict' USING ERRCODE='P0409';
    END IF;
  END IF;
  IF p_action='create' THEN
    INSERT INTO hr.company(code,name_ar,name_en,name_fr,tax_number,registration_number,nssf_number,address,phone,currency)
      VALUES(p_fields->>'code',p_fields->>'name_ar',p_fields->>'name_en',p_fields->>'name_fr',
        p_fields->>'tax_number',p_fields->>'registration_number',p_fields->>'nssf_number',
        p_fields->>'address',p_fields->>'phone',p_fields->>'currency') RETURNING * INTO changed;
    INSERT INTO hr.membership(company_id,user_id) VALUES(changed.id,actor);
    INSERT INTO hr.company_role VALUES(changed.id,'administrator','Administrator');
    INSERT INTO hr.role_permission SELECT changed.id,'administrator',permission FROM
      unnest(ARRAY['company.read','company.manage','branch.read','branch.manage']) AS permission;
    INSERT INTO hr.user_company_role VALUES(changed.id,actor,'administrator');
  ELSIF p_action='edit' THEN
    UPDATE hr.company SET code=p_fields->>'code',name_ar=p_fields->>'name_ar',
      name_en=p_fields->>'name_en',name_fr=p_fields->>'name_fr',tax_number=p_fields->>'tax_number',
      registration_number=p_fields->>'registration_number',nssf_number=p_fields->>'nssf_number',
      address=p_fields->>'address',phone=p_fields->>'phone',currency=p_fields->>'currency',version=version+1
      WHERE id=p_id RETURNING * INTO changed;
  ELSE
    UPDATE hr.company SET archived_at=now(),version=version+1 WHERE id=p_id RETURNING * INTO changed;
  END IF;
  result := to_jsonb(changed);
  INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
    VALUES(changed.id,actor,'company.'||p_action,changed.id,
      jsonb_build_object('previous',CASE WHEN p_action<>'create' THEN to_jsonb(prior) END,'new',result));
  INSERT INTO hr.company_write_receipt VALUES(actor,p_operation,signature,result);
  RETURN result;
END
$$;
REVOKE ALL ON FUNCTION hr.write_company(text,uuid,integer,uuid,jsonb) FROM PUBLIC;
