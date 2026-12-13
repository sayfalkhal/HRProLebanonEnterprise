ALTER TABLE hr.company
  ADD COLUMN version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  ADD COLUMN tax_number text NOT NULL DEFAULT '' CHECK (length(tax_number) <= 80),
  ADD COLUMN registration_number text NOT NULL DEFAULT '' CHECK (length(registration_number) <= 80),
  ADD COLUMN nssf_number text NOT NULL DEFAULT '' CHECK (length(nssf_number) <= 80),
  ADD COLUMN address text NOT NULL DEFAULT '' CHECK (length(address) <= 320),
  ADD COLUMN phone text NOT NULL DEFAULT '' CHECK (length(phone) <= 80),
  ADD COLUMN currency text NOT NULL DEFAULT 'LBP' CHECK (currency ~ '^[A-Z]{3}$');

CREATE TABLE hr.company_creator (
  user_id uuid PRIMARY KEY REFERENCES hr.app_user(id)
);
ALTER TABLE hr.company_creator ENABLE ROW LEVEL SECURITY;
CREATE POLICY creator_self ON hr.company_creator FOR SELECT USING (user_id=hr.actor_id());

-- Upgrade only administrators enrolled by the original host bootstrap.
INSERT INTO hr.company_creator(user_id)
  SELECT DISTINCT user_id FROM hr.audit_event WHERE action='host.bootstrap' AND user_id IS NOT NULL;
INSERT INTO hr.role_permission(company_id,role_code,permission)
  SELECT r.company_id,r.role_code,'company.manage' FROM hr.company_role r
  WHERE r.role_code='administrator' AND EXISTS (
    SELECT 1 FROM hr.audit_event e WHERE e.company_id=r.company_id AND e.action='host.bootstrap'
  ) ON CONFLICT DO NOTHING;

CREATE TABLE hr.company_write_receipt (
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  digest bytea NOT NULL,
  result jsonb NOT NULL,
  PRIMARY KEY (user_id,operation_id)
);
REVOKE ALL ON hr.company_write_receipt FROM PUBLIC;

-- Called only by the checked functions below, including archive retries.
CREATE FUNCTION hr.assigned_permission(p_company_id uuid,p_permission text)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (
    SELECT 1 FROM hr.permission_grant g
    WHERE g.company_id=p_company_id AND g.user_id=hr.actor_id() AND g.permission=p_permission
    UNION ALL
    SELECT 1 FROM hr.user_company_role u JOIN hr.role_permission rp USING(company_id,role_code)
    WHERE u.company_id=p_company_id AND u.user_id=hr.actor_id() AND rp.permission=p_permission
  )
$$;
REVOKE ALL ON FUNCTION hr.assigned_permission(uuid,text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.can_access(p_company_id uuid,p_permission text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.company c WHERE c.id=p_company_id AND c.archived_at IS NULL)
     AND hr.assigned_permission(p_company_id,p_permission)
$$;

CREATE FUNCTION hr.write_company(p_action text,p_id uuid,p_version integer,p_operation uuid,p_fields jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  actor uuid := hr.actor_id();
  signature bytea := sha256(convert_to(jsonb_build_array(p_action,p_id,p_version,p_fields)::text,'UTF8'));
  cached hr.company_write_receipt;
  prior hr.company;
  changed hr.company;
  result jsonb;
BEGIN
  IF actor IS NULL OR NOT EXISTS (SELECT 1 FROM hr.app_user WHERE id=actor AND disabled_at IS NULL) THEN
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
