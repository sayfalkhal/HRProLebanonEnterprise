DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_expiry_alert_reader') THEN
    CREATE ROLE hrpro_expiry_alert_reader NOLOGIN BYPASSRLS NOCREATEDB NOCREATEROLE NOINHERIT;
  END IF;
END
$$;
ALTER ROLE hrpro_expiry_alert_reader NOLOGIN BYPASSRLS NOCREATEDB NOCREATEROLE NOINHERIT;

CREATE FUNCTION hr.contract_expiry_alert_page(
  p_company_id uuid,
  p_session_digest bytea,
  p_limit integer,
  p_cursor jsonb
) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  actor uuid := hr.actor_id();
  company_wide boolean;
  branch_ids uuid[] := ARRAY[]::uuid[];
  notice_days integer;
  settings_updated_at timestamptz;
  settings_revision text;
  scope_fingerprint bytea;
  cursor_scope text;
  cursor_ends_on date;
  cursor_employee_no text;
  cursor_employee_id uuid;
  cursor_contract_id uuid;
  today_beirut date;
  row_item record;
  row_count integer := 0;
  has_more boolean := false;
  contracts jsonb := '[]'::jsonb;
  next_cursor jsonb;
  response jsonb;
  last_ends_on date;
  last_employee_no text;
  last_employee_id uuid;
  last_contract_id uuid;
BEGIN
  IF actor IS NULL OR p_company_id IS NULL OR p_session_digest IS NULL
    OR p_limit IS NULL
    OR octet_length(p_session_digest)<>32 OR p_limit NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'permission denied' USING ERRCODE='42501';
  END IF;

  -- Shared with the exclusive authorization writers. Keep this transaction
  -- gate through session validation, scope derivation, settings and page reads.
  PERFORM hr.l07_lock_authz_scope(p_company_id,ARRAY[actor],'shared');

  PERFORM 1 FROM hr.session s
  WHERE s.token_digest=p_session_digest AND s.user_id=actor
    AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp()
  FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;

  PERFORM 1 FROM hr.app_user u
  WHERE u.id=actor AND u.disabled_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;

  PERFORM 1 FROM hr.company c
  WHERE c.id=p_company_id AND c.archived_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;

  PERFORM 1 FROM hr.membership m
  WHERE m.company_id=p_company_id AND m.user_id=actor;
  IF NOT FOUND THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;

  company_wide := hr.can_access(p_company_id,'employee.read_sensitive');
  IF NOT company_wide THEN
    SELECT COALESCE(array_agg(scoped.id ORDER BY scoped.id),ARRAY[]::uuid[])
    INTO branch_ids
    FROM (
      SELECT b.id
      FROM hr.branch b
      WHERE b.company_id=p_company_id AND b.archived_at IS NULL
        AND hr.can_access_branch(p_company_id,b.id,'employee.read_sensitive')
    ) AS scoped;
    IF cardinality(branch_ids)=0 THEN
      RAISE EXCEPTION 'permission denied' USING ERRCODE='42501';
    END IF;
  END IF;

  SELECT s.notice_days,s.updated_at INTO notice_days,settings_updated_at
  FROM hr.contract_expiry_settings s WHERE s.company_id=p_company_id;
  IF NOT FOUND THEN
    -- Migration 033 and the existing endpoint define the real no-row default.
    notice_days := 30;
    settings_revision := 'default:30';
  ELSE
    settings_revision := to_char(settings_updated_at AT TIME ZONE 'UTC',
      'YYYYMMDDHH24MISSUS');
  END IF;

  scope_fingerprint := sha256(convert_to(jsonb_build_array(
    p_company_id,actor,CASE WHEN company_wide THEN 'company' ELSE 'branches' END,
    branch_ids,settings_revision
  )::text,'UTF8'));

  IF p_cursor IS NOT NULL THEN
    IF jsonb_typeof(p_cursor) IS DISTINCT FROM 'object'
      OR (SELECT count(*) FROM jsonb_object_keys(p_cursor))<>6
      OR NOT (p_cursor ?& ARRAY['v','scope','ends_on','employee_no','employee_id','contract_id'])
      OR p_cursor->'v' IS DISTINCT FROM '1'::jsonb
      OR jsonb_typeof(p_cursor->'scope') IS DISTINCT FROM 'string'
      OR jsonb_typeof(p_cursor->'ends_on') IS DISTINCT FROM 'string'
      OR jsonb_typeof(p_cursor->'employee_no') IS DISTINCT FROM 'string'
      OR jsonb_typeof(p_cursor->'employee_id') IS DISTINCT FROM 'string'
      OR jsonb_typeof(p_cursor->'contract_id') IS DISTINCT FROM 'string'
      OR (p_cursor->>'scope') !~ '^[0-9a-f]{64}$'
      OR (p_cursor->>'ends_on') !~ '^\d{4}-\d{2}-\d{2}$'
      OR length(p_cursor->>'employee_no')>128
      OR (p_cursor->>'employee_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      OR (p_cursor->>'contract_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      RAISE EXCEPTION 'invalid cursor' USING ERRCODE='22023';
    END IF;
    cursor_scope := p_cursor->>'scope';
    BEGIN
      cursor_ends_on := (p_cursor->>'ends_on')::date;
      cursor_employee_id := (p_cursor->>'employee_id')::uuid;
      cursor_contract_id := (p_cursor->>'contract_id')::uuid;
    EXCEPTION WHEN invalid_text_representation OR datetime_field_overflow THEN
      RAISE EXCEPTION 'invalid cursor' USING ERRCODE='22023';
    END;
    IF to_char(cursor_ends_on,'YYYY-MM-DD')<>(p_cursor->>'ends_on') THEN
      RAISE EXCEPTION 'invalid cursor' USING ERRCODE='22023';
    END IF;
    cursor_employee_no := p_cursor->>'employee_no';
    IF cursor_scope<>encode(scope_fingerprint,'hex') THEN
      RAISE EXCEPTION 'permission denied' USING ERRCODE='42501';
    END IF;
  END IF;

  today_beirut := (now() AT TIME ZONE 'Asia/Beirut')::date;
  FOR row_item IN
    SELECT e.id AS employee_id,e.employee_no,c.id AS contract_id,c.contract_type,
      c.ends_on,(c.ends_on-today_beirut)::integer AS days_remaining
    FROM hr.employee_contract c
    JOIN hr.employee e ON e.company_id=c.company_id AND e.id=c.employee_id
    WHERE c.company_id=p_company_id AND c.contract_type='fixed_term' AND c.status='signed'
      AND c.ends_on>=today_beirut AND c.ends_on<=today_beirut+notice_days
      AND e.archived_at IS NULL
      AND (company_wide OR e.branch_id=ANY(branch_ids))
      AND (cursor_ends_on IS NULL OR
        ROW(c.ends_on,e.employee_no,e.id,c.id)>
          ROW(cursor_ends_on,cursor_employee_no,cursor_employee_id,cursor_contract_id))
    ORDER BY c.ends_on,e.employee_no,e.id,c.id
    LIMIT (p_limit+1)
  LOOP
    row_count := row_count+1;
    IF row_count>p_limit THEN
      has_more := true;
      EXIT;
    END IF;
    contracts := contracts || jsonb_build_array(jsonb_build_object(
      'employee_id',row_item.employee_id,
      'employee_no',row_item.employee_no,
      'contract_id',row_item.contract_id,
      'contract_type',row_item.contract_type,
      'ends_on',row_item.ends_on,
      'days_remaining',row_item.days_remaining
    ));
    last_ends_on := row_item.ends_on;
    last_employee_no := row_item.employee_no;
    last_employee_id := row_item.employee_id;
    last_contract_id := row_item.contract_id;
  END LOOP;

  IF has_more THEN
    next_cursor := jsonb_build_object(
      'v',1,'scope',encode(scope_fingerprint,'hex'),
      'ends_on',last_ends_on,'employee_no',last_employee_no,
      'employee_id',last_employee_id,'contract_id',last_contract_id
    );
  END IF;

  response := jsonb_build_object(
    'contracts',contracts,'limit',p_limit,'has_more',has_more,
    'next_cursor',next_cursor,'notice_days_visible',company_wide
  );
  IF company_wide THEN
    response := response || jsonb_build_object('notice_days',notice_days);
  END IF;
  RETURN response;
END
$$;

GRANT USAGE ON SCHEMA hr TO hrpro_expiry_alert_reader;
GRANT SELECT (token_digest,user_id,expires_at,revoked_at) ON hr.session TO hrpro_expiry_alert_reader;
GRANT UPDATE (revoked_at) ON hr.session TO hrpro_expiry_alert_reader;
GRANT SELECT (id,disabled_at) ON hr.app_user TO hrpro_expiry_alert_reader;
GRANT SELECT (id,archived_at) ON hr.company TO hrpro_expiry_alert_reader;
GRANT SELECT (company_id,user_id) ON hr.membership TO hrpro_expiry_alert_reader;
GRANT SELECT (id,company_id,archived_at) ON hr.branch TO hrpro_expiry_alert_reader;
GRANT SELECT (company_id,notice_days,updated_at) ON hr.contract_expiry_settings TO hrpro_expiry_alert_reader;
GRANT SELECT (company_id,id,employee_no,branch_id,archived_at) ON hr.employee TO hrpro_expiry_alert_reader;
GRANT SELECT (company_id,id,employee_id,contract_type,status,ends_on) ON hr.employee_contract TO hrpro_expiry_alert_reader;
GRANT EXECUTE ON FUNCTION hr.actor_id(),hr.can_access(uuid,text),
  hr.can_access_branch(uuid,uuid,text),hr.l07_lock_authz_scope(uuid,uuid[],text)
  TO hrpro_expiry_alert_reader;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.contract_expiry_alert_page(uuid,bytea,integer,jsonb) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.contract_expiry_alert_page(uuid,bytea,integer,jsonb) TO hr_dev_api';
  END IF;
END
$$;

GRANT CREATE ON SCHEMA hr TO hrpro_expiry_alert_reader;
ALTER FUNCTION hr.contract_expiry_alert_page(uuid,bytea,integer,jsonb)
  OWNER TO hrpro_expiry_alert_reader;
REVOKE CREATE ON SCHEMA hr FROM hrpro_expiry_alert_reader;
REVOKE ALL ON FUNCTION hr.contract_expiry_alert_page(uuid,bytea,integer,jsonb) FROM PUBLIC;
