-- New company audit snapshots retain safe identity fields and explicitly
-- redact every other row value. Historical audit_event rows are left intact;
-- they remain subject to the existing audit access policy. Destructive
-- historical cleanup requires a separate owner decision.
CREATE FUNCTION hr.company_audit_snapshot(p_row jsonb)
RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,hr AS $$
  SELECT COALESCE(
    jsonb_object_agg(
      field.key,
      CASE
        WHEN field.key = ANY(ARRAY['code','name_ar','name_en','name_fr','currency'])
          THEN field.value
        ELSE to_jsonb('[REDACTED]'::text)
      END ORDER BY field.key
    ),
    '{}'::jsonb
  )
  FROM jsonb_each(COALESCE(p_row,'{}'::jsonb)) AS field(key,value)
$$;
REVOKE ALL ON FUNCTION hr.company_audit_snapshot(jsonb) FROM PUBLIC;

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
  previous_snapshot jsonb;
  new_snapshot jsonb;
  changed_fields text[];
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
    previous_snapshot := to_jsonb(prior);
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
  new_snapshot := result;

  SELECT COALESCE(array_agg(fields.key ORDER BY fields.key),ARRAY[]::text[])
  INTO changed_fields
  FROM (
    SELECT keys.key
    FROM jsonb_object_keys(COALESCE(previous_snapshot,'{}'::jsonb)) AS keys(key)
    UNION
    SELECT keys.key
    FROM jsonb_object_keys(COALESCE(new_snapshot,'{}'::jsonb)) AS keys(key)
  ) AS fields
  WHERE previous_snapshot->fields.key IS DISTINCT FROM new_snapshot->fields.key;

  INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
    VALUES(changed.id,actor,'company.'||p_action,changed.id,
      jsonb_build_object(
        'previous',CASE WHEN previous_snapshot IS NULL THEN NULL
          ELSE hr.company_audit_snapshot(previous_snapshot) END,
        'new',hr.company_audit_snapshot(new_snapshot),
        'changed_fields',to_jsonb(changed_fields)
      ));
  INSERT INTO hr.company_write_receipt VALUES(actor,p_operation,signature,result);
  RETURN result;
END
$$;
REVOKE ALL ON FUNCTION hr.write_company(text,uuid,integer,uuid,jsonb) FROM PUBLIC;
